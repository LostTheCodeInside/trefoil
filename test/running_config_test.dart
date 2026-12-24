import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/loopback_auth.dart';
import 'package:trefoil/core/profile/config_builder.dart';
import 'package:trefoil/core/profile/profile_store.dart';
import 'package:trefoil/core/profile/routing.dart';
import 'package:trefoil/core/tunnel_channel.dart';
import 'package:trefoil/core/tunnel_controller.dart';
import 'package:trefoil/core/tunnel_status.dart';

class _FakeChannel extends TunnelChannel {
  final _status = StreamController<TunnelStatus>.broadcast();
  final _logs = StreamController<List<CoreLogEntry>>.broadcast();
  final _groups = StreamController<List<OutboundGroup>>.broadcast();
  final _traffic = StreamController<TrafficSplit>.broadcast();

  @override
  Stream<TunnelStatus> get status => _status.stream;
  @override
  Stream<List<CoreLogEntry>> get logs => _logs.stream;
  @override
  Stream<List<OutboundGroup>> get groups => _groups.stream;
  @override
  Stream<TrafficSplit> get trafficSplit => _traffic.stream;

  /// What the native side reports at launch: by default, nothing running.
  TunnelStatus launchStatus = TunnelStatus.disconnected;

  /// The config generation the native side holds, as [configVersion] reports it.
  int heldConfigVersion = 0;

  @override
  Future<TunnelStatus> currentStatus() async => launchStatus;

  @override
  Future<int> configVersion() async => heldConfigVersion;

  /// Every start and stop, in order. The platform side is fire-and-forget, so the
  /// order and the timing of these calls is the whole of what the app controls.
  final calls = <String>[];

  /// Holds the VPN consent open, which is the longest a connect can wait for anything.
  Completer<bool>? consent;

  @override
  Future<bool> prepare() async => consent == null ? true : await consent!.future;

  /// What the last start handed the native side, for tests that check the parts
  /// agree with each other.
  ({
    String config,
    String? xrayConfig,
    String? amneziaConfig,
    LoopbackAuth? amneziaSocks,
    bool replace,
  })?
  lastStart;

  @override
  Future<void> start({
    required String config,
    required String profileName,
    String? xrayConfig,
    String? amneziaConfig,
    LoopbackAuth? amneziaSocks,
    String proxyLabel = 'Proxy',
    String directLabel = 'Direct',
    String groupName = '',
    bool replace = false,
  }) async {
    calls.add('start');
    lastStart = (
      config: config,
      xrayConfig: xrayConfig,
      amneziaConfig: amneziaConfig,
      amneziaSocks: amneziaSocks,
      replace: replace,
    );
  }

  @override
  Future<void> stop() async => calls.add('stop');

  /// Every selection the app ordered, as (group, outbound).
  final selections = <(String, String)>[];

  @override
  Future<void> selectOutbound({required String group, required String outbound}) async {
    selections.add((group, outbound));
  }

  void tick(TunnelStatus value) => _status.add(value);
  void log(String message) => _logs.add([CoreLogEntry(level: 5, message: message)]);
  void split(TrafficSplit value) => _traffic.add(value);

  /// One selector group holding one server, which is what the core publishes.
  void group({required String tag, required int delayMs, required int testedAt}) => _groups.add([
    OutboundGroup(
      tag: 'proxy',
      type: 'selector',
      selected: tag,
      selectable: true,
      items: [OutboundItem(tag: tag, type: 'vless', delayMs: delayMs, testedAt: testedAt)],
    ),
  ]);

  Future<void> close() async {
    await _status.close();
    await _logs.close();
    await _groups.close();
    await _traffic.close();
  }
}

/// What the app knows about the config the tunnel is running, and when it says that
/// config is out of date.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The binding answers every request with 400; these talk to a real loopback server.
  HttpOverrides.global = null;
  const started = TunnelStatus(stage: TunnelStage.started, trafficAvailable: true);

  late HttpServer http;
  late Directory dir;
  late _FakeChannel channel;
  late TunnelController controller;
  var subscription = '';
  String? interval;
  var subscriptionRequests = 0;
  var ruleSetDown = false;
  var ruleSetRequests = 0;

  late Directory support;

  setUpAll(() {
    // Where the rule sets go; the store asks the platform for its folder.
    support = Directory.systemTemp.createTempSync('trefoil-support');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => support.path,
    );
  });

  tearDownAll(() => support.deleteSync(recursive: true));

  setUp(() async {
    // One store for the whole run, so what one test downloaded is gone before the next.
    final ruleSets = Directory('${support.path}/rule-sets');
    if (ruleSets.existsSync()) {
      for (final file in ruleSets.listSync()) {
        file.deleteSync();
      }
    }
    ruleSetDown = false;
    ruleSetRequests = 0;
    interval = null;
    subscriptionRequests = 0;
    http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((request) async {
      if (request.uri.path.endsWith('.srs')) {
        ruleSetRequests++;
        if (ruleSetDown) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
        } else {
          request.response.add([0x53, 0x52, 0x53, 3, ...List.filled(60, 7)]);
        }
      } else {
        subscriptionRequests++;
        if (interval case final hours?) {
          request.response.headers.set('profile-update-interval', hours);
        }
        request.response.write(subscription);
      }
      await request.response.close();
    });
    dir = Directory.systemTemp.createTempSync('trefoil-running');
    channel = _FakeChannel();
    controller = TunnelController(
      channel: channel,
      store: ProfileStore(directory: dir),
    );
    await controller.init();
  });

  tearDown(() async {
    controller.dispose();
    await channel.close();
    await http.close(force: true);
    dir.deleteSync(recursive: true);
  });

  String url(String path) => 'http://127.0.0.1:${http.port}/$path';

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 100));

  Future<void> connect() async {
    await controller.connect();
    channel.tick(started);
    await settle();
  }

  group('a server whose settings changed under the same name', () {
    String link(int port) => 'ss://YWVzLTI1Ni1nY206cGFzcw==@203.0.113.5:$port#Panel';

    setUp(() async {
      subscription = link(8388);
      await controller.importSubscription(name: 'panel', url: url('sub'));
      await connect();
      expect(controller.needsReconnect, isFalse);
    });

    test('asks for a reconnect', () async {
      // A panel rotating its port or key keeps the server's name. Switching to it
      // live would dial what the running config still holds.
      subscription = link(9443);
      await controller.refreshSubscription(controller.subscriptions.single);
      expect(controller.needsReconnect, isTrue);
    });

    test('says nothing when a refresh brings the same servers back', () async {
      await controller.refreshSubscription(controller.subscriptions.single);
      expect(controller.needsReconnect, isFalse);
    });

    test('forgets the old config once the tunnel stops', () async {
      subscription = link(9443);
      await controller.refreshSubscription(controller.subscriptions.single);
      channel.tick(TunnelStatus.disconnected);
      await settle();
      channel.tick(started);
      await settle();
      expect(controller.needsReconnect, isFalse);
    });
  });

  // A tunnel can stay up for days; refreshing only at launch left its servers that old.
  group('subscriptions refresh on their own', () {
    test('the provider\'s interval is kept with the subscription', () async {
      interval = '6';
      subscription = 'ss://YWVzLTI1Ni1nY206cGFzcw==@203.0.113.5:8388#Panel';
      await controller.importSubscription(name: 'panel', url: url('sub'));
      expect(controller.subscriptions.single.updateInterval, const Duration(hours: 6));
      final saved = await ProfileStore(directory: dir).load();
      expect(saved.subscriptions.single.updateInterval, const Duration(hours: 6));
    });

    test('an interval is read in hours, within an hour and a week', () {
      expect(SubscriptionFetcher.intervalOf('12'), const Duration(hours: 12));
      expect(SubscriptionFetcher.intervalOf(' 24 '), const Duration(hours: 24));
      expect(SubscriptionFetcher.intervalOf('100000'), const Duration(hours: 168));
      for (final nothing in [null, '', '0', '-3', '1.5', 'daily']) {
        expect(SubscriptionFetcher.intervalOf(nothing), isNull, reason: nothing);
      }
    });

    Future<TunnelController> launchWith(Subscription stored) async {
      final launchDir = Directory.systemTemp.createTempSync('trefoil-launch');
      addTearDown(() => launchDir.deleteSync(recursive: true));
      await ProfileStore(directory: launchDir).save(ProfileData(subscriptions: [stored]));
      final launched = TunnelController(
        channel: channel,
        store: ProfileStore(directory: launchDir),
      );
      addTearDown(launched.dispose);
      await launched.init();
      await settle();
      return launched;
    }

    test('a subscription past the provider\'s interval is fetched', () async {
      subscription = 'ss://YWVzLTI1Ni1nY206cGFzcw==@203.0.113.5:8388#Panel';
      final launched = await launchWith(
        Subscription(
          id: 'p',
          name: 'panel',
          url: url('sub'),
          updatedAt: DateTime.now().subtract(const Duration(hours: 2)),
          updateInterval: const Duration(hours: 1),
        ),
      );
      expect(subscriptionRequests, 1);
      expect(launched.servers.map((s) => s.tag), ['Panel']);
    });

    test('without one, two hours is not old enough', () async {
      await launchWith(
        Subscription(
          id: 'p',
          name: 'panel',
          url: url('sub'),
          updatedAt: DateTime.now().subtract(const Duration(hours: 2)),
        ),
      );
      expect(subscriptionRequests, 0);
    });
  });

  group('a rule set that could not be downloaded at connect', () {
    setUp(() async {
      subscription = 'ss://YWVzLTI1Ni1nY206cGFzcw==@203.0.113.5:8388#Panel';
      await controller.importSubscription(name: 'panel', url: url('sub'));
      await controller.updateSettings(
        controller.settings.copyWith(
          routing: controller.routing.copyWith(
            enabledPresets: {'geosite-cn'},
            ruleSetSource: RuleSetSource.custom,
            ruleSetBase: url('mirror'),
          ),
        ),
      );
    });

    test('is asked for again once connected, and asks for a reconnect when it lands', () async {
      // Where the network blocks the list's host, the tunnel is the only way to it.
      ruleSetDown = true;
      await controller.connect();
      expect(channel.lastStart!.config, isNot(contains('geosite-cn')));
      expect(controller.unavailablePresets.map((p) => p.id), ['geosite-cn']);
      controller.clearActionError();

      ruleSetDown = false;
      channel.tick(started);
      await settle();
      expect(controller.unavailablePresets, isEmpty);
      expect(controller.needsReconnect, isTrue);
      // Said once, at connect.
      expect(controller.lastActionError, isNull);

      await controller.reconnect();
      expect(channel.lastStart!.config, contains('geosite-cn'));
      expect(controller.needsReconnect, isFalse);
    });

    test('is asked for once per connect, and a second failure is not reported again', () async {
      ruleSetDown = true;
      await controller.connect();
      controller.clearActionError();
      final atConnect = ruleSetRequests;
      channel.tick(started);
      await settle();
      expect(ruleSetRequests, atConnect + 1);
      expect(controller.lastActionError, isNull);
      expect(controller.needsReconnect, isFalse);

      channel.tick(const TunnelStatus(stage: TunnelStage.started));
      await settle();
      expect(ruleSetRequests, atConnect + 1);
    });

    test('is not asked for when this app is outside the tunnel', () async {
      await controller.updateSettings(
        controller.settings.copyWith(
          perApp: const PerAppRules(
            mode: PerAppMode.exclude,
            packages: ['com.lupangoding.trefoil'],
          ),
        ),
      );
      ruleSetDown = true;
      await controller.connect();
      final atConnect = ruleSetRequests;
      channel.tick(started);
      await settle();
      expect(ruleSetRequests, atConnect);
    });
  });
}
