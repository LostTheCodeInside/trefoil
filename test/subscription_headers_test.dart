import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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

  Future<void> close() async {
    await _status.close();
    await _logs.close();
    await _groups.close();
    await _traffic.close();
  }
}

/// A provider on loopback that remembers what each fetch sent and answers with
/// whatever headers the test sets.
class _Provider {
  late final HttpServer _server;
  final requests = <HttpHeaders>[];
  Map<String, String> headers = {};

  /// Answers 404 to a fetch without a device ID, as device-limited panels do.
  bool wantsHwid = false;

  String get url => 'http://127.0.0.1:${_server.port}/sub';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) {
      requests.add(request.headers);
      final response = request.response;
      if (wantsHwid && request.headers.value('x-hwid') == null) {
        response.statusCode = HttpStatus.notFound;
      } else {
        headers.forEach(response.headers.set);
        response.write('ss://YWVzLTI1Ni1nY206cGFzcw==@1.2.3.4:8388#one\n');
      }
      response.close();
    });
  }

  Future<void> stop() => _server.close(force: true);
}

void main() {
  setUpAll(() => HttpOverrides.global = null);

  group('header values', () {
    test('base64: text is decoded, plain text kept', () {
      final encoded = base64.encode(utf8.encode('Привет VPN'));
      expect(SubscriptionFetcher.textOf('base64:$encoded', 64), 'Привет VPN');
      expect(SubscriptionFetcher.textOf('  My VPN ', 64), 'My VPN');
      expect(SubscriptionFetcher.textOf('', 64), isNull);
      expect(SubscriptionFetcher.textOf('base64:%%%', 64), isNull);
    });

    test('control characters cannot break the line, and length is capped', () {
      expect(SubscriptionFetcher.textOf('a\nb\tc', 64), 'a b c');
      expect(SubscriptionFetcher.textOf('x' * 100, 10), '${'x' * 10}…');
    });

    test('a support link must open a web page or a Telegram chat', () {
      expect(SubscriptionFetcher.supportUrlOf('https://t.me/help'), 'https://t.me/help');
      expect(SubscriptionFetcher.supportUrlOf('tg://resolve?domain=help'), isNotNull);
      for (final bad in [
        'intent://x#Intent;end',
        'file:///sdcard/x',
        'content://x/y',
        'javascript:alert(1)',
        'https://',
        '',
      ]) {
        expect(SubscriptionFetcher.supportUrlOf(bad), isNull, reason: bad);
      }
    });

    test('the device ID fits what panels accept, and differs each time', () {
      final a = Subscription.newHwid();
      final b = Subscription.newHwid();
      expect(a, matches(RegExp(r'^[a-zA-Z0-9=-]{10,64}$')));
      expect(a, isNot(b));
    });

    test('what is saved is checked again on the way back in', () {
      final restored = Subscription.fromJson({
        'id': '1',
        'name': 'n',
        'url': 'https://x.example',
        'supportUrl': 'intent://evil',
        'announce': 'Line\none',
        'hwid': 'bad id!',
      });
      expect(restored.supportUrl, isNull);
      expect(restored.announce, 'Line one');
      expect(restored.hwid, isNull);

      final kept = Subscription.fromJson(
        const Subscription(
          id: '1',
          name: 'n',
          url: 'https://x.example',
          supportUrl: 'https://t.me/help',
          announce: 'Maintenance tonight',
          hwid: '0123456789abcdef',
        ).toJson(),
      );
      expect(kept.supportUrl, 'https://t.me/help');
      expect(kept.announce, 'Maintenance tonight');
      expect(kept.hwid, '0123456789abcdef');
    });
  });

  group('with a provider', () {
    late _Provider provider;
    late Directory dir;
    late _Channel channel;
    late TunnelController controller;

    setUp(() async {
      provider = _Provider();
      await provider.start();
      dir = Directory.systemTemp.createTempSync('trefoil-subhdr');
      channel = _Channel();
      controller = TunnelController(
        channel: channel,
        store: ProfileStore(directory: dir),
      );
      await controller.init();
    });

    tearDown(() async {
      controller.dispose();
      await channel.close();
      await provider.stop();
      dir.deleteSync(recursive: true);
    });

    test('no device ID goes out unless it is turned on', () async {
      expect(await controller.importSubscription(name: 'x', url: provider.url), isTrue);
      expect(provider.requests.single.value('x-hwid'), isNull);
      expect(provider.requests.single.value('x-device-os'), isNull);
    });

    test('turned on, it goes out on every fetch and stays the same', () async {
      await controller.importSubscription(name: 'x', url: provider.url);
      provider.wantsHwid = true;
      expect(await controller.setSubscriptionHwid(controller.subscriptions.single, true), isTrue);
      await controller.refreshSubscription(controller.subscriptions.single);
      final sent = provider.requests.skip(1).map((h) => h.value('x-hwid')).toList();
      expect(sent, hasLength(2));
      expect(sent.first, controller.subscriptions.single.hwid);
      expect(sent.toSet(), hasLength(1));

      await controller.setSubscriptionHwid(controller.subscriptions.single, false);
      expect(controller.subscriptions.single.hwid, isNull);
    });

    test('the provider names itself when the user did not', () async {
      provider.headers = {
        'profile-title': 'base64:${base64.encode(utf8.encode('Fast VPN'))}',
        'support-url': 'https://t.me/fastvpn',
        'announce': 'New servers in Tokyo',
      };
      await controller.importSubscription(name: '', url: provider.url);
      final sub = controller.subscriptions.single;
      expect(sub.name, 'Fast VPN');
      expect(sub.supportUrl, 'https://t.me/fastvpn');
      expect(sub.announce, 'New servers in Tokyo');
    });

    test('a name the user gave is kept over the provider one', () async {
      provider.headers = {'profile-title': 'Fast VPN'};
      await controller.importSubscription(name: 'Mine', url: provider.url);
      await controller.refreshSubscription(controller.subscriptions.single);
      expect(controller.subscriptions.single.name, 'Mine');
    });

    test('a refresh names a subscription still called by its address', () async {
      await controller.importSubscription(name: '', url: provider.url);
      expect(controller.subscriptions.single.name, '127.0.0.1');
      provider.headers = {'profile-title': 'Fast VPN', 'announce': 'Hi'};
      await controller.refreshSubscription(controller.subscriptions.single);
      expect(controller.subscriptions.single.name, 'Fast VPN');
      expect(controller.subscriptions.single.announce, 'Hi');

      // A notice the provider took down goes from here too.
      provider.headers = {};
      await controller.refreshSubscription(controller.subscriptions.single);
      expect(controller.subscriptions.single.announce, isNull);
      expect(controller.subscriptions.single.name, 'Fast VPN');
    });
  });
}
