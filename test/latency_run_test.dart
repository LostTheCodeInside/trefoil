import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/config_builder.dart';
import 'package:trefoil/core/profile/profile_store.dart';
import 'package:trefoil/core/tunnel_channel.dart';
import 'package:trefoil/core/tunnel_controller.dart';
import 'package:trefoil/core/tunnel_status.dart';

class _Channel extends TunnelChannel {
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

  @override
  Future<TunnelStatus> currentStatus() async => TunnelStatus.disconnected;

  @override
  Future<int> configVersion() async => ConfigBuilder.generatedConfigVersion;

  /// What each latency test asked the core to measure.
  final tests = <String>[];

  /// Set to make the core refuse the next test.
  TunnelException? refusal;

  /// Set to hold the reply to the next test until it completes.
  Completer<void>? reply;

  @override
  Future<void> urlTest([String group = 'proxy']) async {
    tests.add(group);
    if (refusal case final refusal?) throw refusal;
    await reply?.future;
  }

  void tick(TunnelStatus value) => _status.add(value);

  /// The core's report: each server's delay and when it was measured, in unix seconds.
  void report(Map<String, (int, int)> readings, {String selected = 'alpha'}) => _groups.add([
    OutboundGroup(
      tag: ConfigBuilder.proxyTag,
      type: 'selector',
      selected: selected,
      selectable: true,
      items: [
        for (final MapEntry(key: tag, value: (delay, testedAt)) in readings.entries)
          OutboundItem(tag: tag, type: 'vless', delayMs: delay, testedAt: testedAt),
      ],
    ),
  ]);

  Future<void> close() async {
    await _status.close();
    await _logs.close();
    await _groups.close();
    await _traffic.close();
  }
}

void main() {
  late _Channel channel;
  late TunnelController controller;

  const connected = TunnelStatus(stage: TunnelStage.started, trafficAvailable: true);
  const old = 1700000000;
  int now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// A stream event arrives a microtask after it is sent.
  Future<void> deliver(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  Future<void> connect(
    WidgetTester tester, {
    Map<String, (int, int)> readings = const {'alpha': (100, old), 'bravo': (200, old)},
  }) async {
    final dir = Directory.systemTemp.createTempSync('trefoil-latency');
    addTearDown(() => dir.deleteSync(recursive: true));
    channel = _Channel();
    addTearDown(channel.close);
    controller = TunnelController(
      channel: channel,
      store: ProfileStore(directory: dir),
    );
    addTearDown(controller.dispose);
    await tester.runAsync(controller.init);
    channel.tick(connected);
    channel.report(readings);
    await deliver(tester);
  }

  group('testing every server', () {
    testWidgets('asks the core once, and taps during it do nothing', (tester) async {
      await connect(tester);
      unawaited(controller.testLatency());
      await deliver(tester);
      expect(channel.tests, [ConfigBuilder.proxyTag]);
      expect(controller.isTesting, isTrue);

      unawaited(controller.testLatency());
      unawaited(controller.checkHealth());
      await deliver(tester);
      expect(channel.tests, [ConfigBuilder.proxyTag]);
      await tester.pump(TunnelController.testBudget(2));
    });

    // The core answers the call at once and reports later, so the call returning
    // says nothing about the test being over.
    testWidgets('stays on until a report carries the answer', (tester) async {
      await connect(tester);
      unawaited(controller.testLatency());
      await deliver(tester);

      // A switch made meanwhile: a new report, with the readings as they were.
      channel.report({'alpha': (100, old), 'bravo': (200, old)}, selected: 'bravo');
      await deliver(tester);
      expect(controller.isTesting, isTrue, reason: 'no reading in that report is new');

      // A late answer to an earlier test of one server is not this test's answer:
      // the core writes all of a group test's readings at once.
      channel.report({'alpha': (110, now() + 1), 'bravo': (200, old)}, selected: 'bravo');
      await deliver(tester);
      expect(controller.isTesting, isTrue, reason: 'bravo still has its old reading');

      // How the core reports a test: the servers that answered with a new reading,
      // the ones that failed with none at all.
      channel.report({'alpha': (120, now() + 1), 'bravo': (0, 0)});
      await deliver(tester);
      expect(controller.isTesting, isFalse);
      expect(controller.latency['alpha']!.delayMs, 120);
      final bravo = controller.latency['bravo']!;
      expect(bravo.isMeasured, isTrue, reason: 'a failure, not "never tested"');
      expect(bravo.isReachable, isFalse);
    });

    // Every server failed, and none had a reading to lose: the core reports the
    // groups again exactly as they were.
    testWidgets('a repeat of the last report is the answer', (tester) async {
      await connect(tester, readings: {'alpha': (0, 0), 'bravo': (0, 0)});
      unawaited(controller.testLatency());
      await deliver(tester);
      expect(controller.isTesting, isTrue);

      channel.report({'alpha': (0, 0), 'bravo': (0, 0)});
      await deliver(tester);
      expect(controller.isTesting, isFalse);
      final alpha = controller.latency['alpha']!;
      expect(alpha.isMeasured, isTrue, reason: 'a failure, not "never tested"');
      expect(alpha.isReachable, isFalse);
    });

    // The core starts the test and answers at once, so a quick failure can come in
    // before the reply does.
    testWidgets('a repeat that beats the reply still ends the test', (tester) async {
      await connect(tester, readings: {'alpha': (0, 0), 'bravo': (0, 0)});
      channel.reply = Completer();
      unawaited(controller.testLatency());
      await deliver(tester);

      channel.report({'alpha': (0, 0), 'bravo': (0, 0)});
      await deliver(tester);
      expect(controller.isTesting, isTrue, reason: 'the request is not through yet');

      channel.reply!.complete();
      await deliver(tester);
      expect(controller.isTesting, isFalse);
      expect(controller.latency['alpha']!.isReachable, isFalse);
    });

    testWidgets('a test that never reports ends at its deadline as failed', (tester) async {
      await connect(tester);
      unawaited(controller.testLatency());
      await deliver(tester);

      await tester.pump(TunnelController.testBudget(2) - const Duration(seconds: 1));
      expect(controller.isTesting, isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.isTesting, isFalse);
      expect(controller.latency['alpha']!.isReachable, isFalse);
      expect(controller.health, TunnelHealth.stalled);

      // A newer reading wins over the remembered failure.
      channel.report({'alpha': (90, now() + 5), 'bravo': (200, old)});
      await deliver(tester);
      expect(controller.latency['alpha']!.delayMs, 90);
      expect(controller.health, TunnelHealth.healthy);
    });

    testWidgets('a refused test ends at once', (tester) async {
      await connect(tester);
      channel.refusal = const TunnelException('failed', 'no core');
      unawaited(controller.testLatency());
      await deliver(tester);
      expect(controller.isTesting, isFalse);
      expect(controller.latency['alpha']!.delayMs, 100, reason: 'not marked failed');
    });

    test('the deadline covers the core testing ten at a time', () {
      expect(TunnelController.testBudget(1), const Duration(seconds: 30));
      expect(TunnelController.testBudget(10), const Duration(seconds: 30));
      expect(TunnelController.testBudget(11), const Duration(seconds: 45));
    });
  });

  group('the server in use', () {
    testWidgets('the health check measures it alone', (tester) async {
      await connect(tester);
      unawaited(controller.checkHealth());
      await deliver(tester);
      expect(channel.tests, ['alpha']);

      channel.report({'alpha': (80, now() + 1), 'bravo': (200, old)});
      await deliver(tester);
      expect(controller.isTesting, isFalse);
      expect(controller.latency['bravo']!.delayMs, 200, reason: 'not part of the test');
    });

    // Its own round trip would time the plain connection.
    testWidgets('left out of the tunnel, the app asks the core instead', (tester) async {
      await connect(tester);
      await tester.runAsync(
        () => controller.updateSettings(
          controller.settings.copyWith(
            perApp: const PerAppRules(
              mode: PerAppMode.exclude,
              packages: ['com.lupangoding.trefoil'],
            ),
          ),
        ),
      );
      expect(controller.appIsTunnelled, isFalse);
      unawaited(controller.testActiveLatency());
      await deliver(tester);
      expect(channel.tests, ['alpha']);
      await tester.pump(TunnelController.testBudget(1));
    });
  });

  group('reachability', () {
    // Connected, the app's own connections go through the tunnel, and a handshake
    // with it is answered on the phone.
    testWidgets('is not measured through the tunnel', (tester) async {
      await connect(tester);
      expect(controller.canProbeReachability, isFalse);

      await tester.runAsync(
        () => controller.updateSettings(
          controller.settings.copyWith(
            perApp: const PerAppRules(
              mode: PerAppMode.exclude,
              packages: ['com.lupangoding.trefoil'],
            ),
          ),
        ),
      );
      expect(controller.canProbeReachability, isTrue);
    });

    testWidgets('is measured while disconnected', (tester) async {
      await connect(tester);
      channel.tick(TunnelStatus.disconnected);
      await deliver(tester);
      expect(controller.canProbeReachability, isTrue);
    });
  });
}
