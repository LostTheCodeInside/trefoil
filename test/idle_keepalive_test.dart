import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/config_builder.dart';
import 'package:trefoil/core/profile/outbound.dart';
import 'package:trefoil/core/profile/routing.dart';
import 'package:trefoil/core/profile/share_link.dart';
import 'package:trefoil/core/profile/wireguard_config.dart';

Outbound _wireGuard(String tag, String host) => WireGuardConfig.parse('''
[Interface]
PrivateKey = cGVvcGxlIHNob3VsZCBub3QgdXNlIHRoaXMga2V5ISE=
Address = 10.0.0.2/32

[Peer]
PublicKey = bmZnc3dvcmxkIHB1YmxpYyBrZXkgZm9yIHRlc3RzISE=
Endpoint = $host:51820
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
''')!.withTag(tag);

Outbound _amnezia(String tag) => WireGuardConfig.parse('''
[Interface]
PrivateKey = aGVsbG8gd29ybGQgaGVsbG8gd29ybGQgaGVsbG8gMTI=
Address = 10.8.1.2/32
Jc = 3
Jmin = 51
Jmax = 109

[Peer]
PublicKey = bmV4dCBrZXkgbmV4dCBrZXkgbmV4dCBrZXkgbmV4dDI=
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = 192.0.2.12:51820
Persistent_Keepalive = 21
''')!.withTag(tag);

/// Every WireGuard endpoint in the config kept its own keepalive timer, so a list of
/// them woke the radio every few seconds for servers nobody was using.
void main() {
  final one = _wireGuard('one', '203.0.113.1');
  final two = _wireGuard('two', '203.0.113.2');
  final ss = ShareLink.parse('ss://YWVzLTI1Ni1nY206cGFzcw==@203.0.113.5:8388#ss')!;
  const builder = ConfigBuilder(routing: RoutingSettings());

  Map<String, Object?> peerOf(Map<String, Object?> config, String tag) {
    final endpoint = (config['endpoints']! as List).cast<Map<String, Object?>>().firstWhere(
      (e) => e['tag'] == tag,
    );
    return ((endpoint['peers']! as List).single as Map).cast<String, Object?>();
  }

  test('only the server in use keeps its keepalive', () {
    final config = builder.buildMap(two, servers: [one, two, ss]);
    expect(peerOf(config, 'two')['persistent_keepalive_interval'], 25);
    expect(peerOf(config, 'one'), isNot(contains('persistent_keepalive_interval')));
    // The rest of the peer is untouched, so the server can still be switched to.
    expect(peerOf(config, 'one')['address'], '203.0.113.1');
  });

  test('the stored server keeps its keepalive for when it is chosen', () {
    builder.buildMap(two, servers: [one, two]);
    expect(jsonEncode(one.json), contains('persistent_keepalive_interval'));
    final config = builder.buildMap(one, servers: [one, two]);
    expect(peerOf(config, 'one')['persistent_keepalive_interval'], 25);
  });

  group('AmneziaWG', () {
    final awg = _amnezia('awg');

    test('runs without keepalives while another server is in use', () {
      final conf = ConfigBuilder.amneziaConfFor(awg, ss);
      expect(conf.toLowerCase(), isNot(contains('keepalive')));
      expect(conf, contains('Endpoint = 192.0.2.12:51820'));
      expect(conf, contains('Jc = 3'));
    });

    test('keeps them when it is the one in use', () {
      expect(ConfigBuilder.amneziaConfFor(awg, awg), awg.amneziaConf);
    });
  });
}
