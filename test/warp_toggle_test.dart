import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/config_builder.dart';
import 'package:trefoil/core/profile/profile_store.dart';
import 'package:trefoil/core/profile/routing.dart';
import 'package:trefoil/core/profile/share_link.dart';
import 'package:trefoil/core/profile/warp.dart';
import 'package:trefoil/core/tunnel_channel.dart';
import 'package:trefoil/core/tunnel_controller.dart';
import 'package:trefoil/core/tunnel_status.dart';

class _Channel extends TunnelChannel {
  @override
  Stream<TunnelStatus> get status => const Stream.empty();
  @override
  Stream<List<CoreLogEntry>> get logs => const Stream.empty();
  @override
  Stream<List<OutboundGroup>> get groups => const Stream.empty();
  @override
  Stream<TrafficSplit> get trafficSplit => const Stream.empty();
  @override
  Future<TunnelStatus> currentStatus() async => TunnelStatus.disconnected;

  /// Registering an account starts with a key, so this counts registrations.
  int registrations = 0;

  @override
  Future<String> generateWireGuardKey() async {
    registrations++;
    throw const TunnelException('offline', 'no network in tests');
  }
}

/// A WARP+ key is paid for and bound to the account. Turning WARP off used to throw
/// the account away, and the key with it.
void main() {
  final account = WarpAccount(
    privateKey: 'key',
    peerPublicKey: 'peer',
    endpointHost: '162.159.192.1',
    endpointPort: 2408,
    addressV4: '172.16.0.2',
    addressV6: '2606:4700:110:8::2',
    reserved: const [1, 2, 3],
    registeredAt: DateTime.utc(2026),
    licensed: true,
  );

  late Directory dir;
  late _Channel channel;
  late TunnelController controller;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('trefoil-warp');
    channel = _Channel();
    controller = TunnelController(
      channel: channel,
      store: ProfileStore(directory: dir),
    );
    await controller.init();
    await controller.updateSettings(
      controller.settings.copyWith(routing: RoutingSettings(warp: account)),
    );
  });

  tearDown(() {
    controller.dispose();
    dir.deleteSync(recursive: true);
  });

  test('turning WARP off keeps the account and its WARP+ key', () async {
    await controller.disableWarp();
    expect(controller.routing.hasWarp, isFalse);
    expect(controller.routing.warp?.licensed, isTrue);

    // And it is still there after the profile is read back.
    final reread = TunnelController(
      channel: channel,
      store: ProfileStore(directory: dir),
    );
    addTearDown(reread.dispose);
    await reread.init();
    expect(reread.routing.hasWarp, isFalse);
    expect(reread.routing.warp?.licensed, isTrue);
  });

  test('turning it back on uses the kept account', () async {
    await controller.disableWarp();
    await controller.enableWarp();
    expect(channel.registrations, 0, reason: 'no new registration');
    expect(controller.routing.hasWarp, isTrue);
    expect(controller.routing.warp?.licensed, isTrue);
  });

  test('deleting forgets the account, and turning on again registers anew', () async {
    await controller.deleteWarp();
    expect(controller.routing.warp, isNull);
    expect(controller.routing.hasWarp, isFalse);

    await controller.enableWarp();
    expect(channel.registrations, 1);
  });

  group('in the config', () {
    final server = ShareLink.parse('trojan://pw@a.example:443#A')!;
    Map<String, Object?> config(RoutingSettings routing) =>
        ConfigBuilder(routing: routing).buildMap(server, servers: [server]);
    bool toWarp(Map<String, Object?> c) => ((c['route'] as Map)['rules'] as List)
        .cast<Map<String, Object?>>()
        .any((rule) => rule['outbound'] == ConfigBuilder.warpTag);

    test('a kept account that is off adds no endpoint and no WARP rule', () {
      final off = RoutingSettings(
        warp: account,
        warpOn: false,
        warpForAll: true,
        rules: const [
          RoutingRule(match: RuleMatch.domainSuffix, value: 'example.org', action: RuleAction.warp),
        ],
      );
      expect(off.warpIsFinal, isFalse);
      final c = config(off);
      expect(c.containsKey('endpoints'), isFalse);
      expect((c['route'] as Map)['final'], ConfigBuilder.proxyTag);
      expect(toWarp(c), isFalse);

      final on = config(off.copyWith(warpOn: true));
      expect((on['endpoints'] as List).single, containsPair('tag', ConfigBuilder.warpTag));
      expect(toWarp(on), isTrue);
    });

    test('the switch round-trips, and older profiles read as on', () {
      final stored = RoutingSettings(warp: account, warpOn: false).toJson();
      expect(RoutingSettings.fromJson(stored).warpOn, isFalse);
      expect(RoutingSettings.fromJson(stored).warp?.licensed, isTrue);
      expect(RoutingSettings.fromJson(stored..remove('warpOn')).hasWarp, isTrue);
    });
  });
}
