import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/clash_config.dart';
import 'package:trefoil/core/profile/config_builder.dart';
import 'package:trefoil/core/profile/outbound.dart';
import 'package:trefoil/core/profile/server_check.dart';
import 'package:trefoil/core/profile/share_link.dart';
import 'package:trefoil/core/profile/wireguard_config.dart';
import 'package:trefoil/core/profile/xray_config.dart';

const _uuid = '11111111-2222-3333-4444-555555555555';

Map<String, Object?> _tls(Outbound out) => out.json['tls']! as Map<String, Object?>;

Map<String, Object?> _stream(Outbound out) =>
    ((((jsonDecode(XrayConfig.build(out)!) as Map)['outbounds'] as List).first
                as Map)['streamSettings']
            as Map)
        .cast<String, Object?>();

void main() {
  group('insecure flags', () {
    test('a vless or trojan link may say true as well as 1', () {
      for (final link in [
        'vless://$_uuid@192.0.2.1:443?security=tls&allowInsecure=true#V',
        'trojan://pass@192.0.2.1:443?allowInsecure=true#T',
        'trojan://pass@192.0.2.1:443?insecure=1#T',
      ]) {
        expect(_tls(ShareLink.parse(link)!)['insecure'], isTrue, reason: link);
      }
    });

    test('hysteria2 and tuic take true too', () {
      expect(
        _tls(ShareLink.parse('hy2://pass@192.0.2.1:443?insecure=true#H')!)['insecure'],
        isTrue,
      );
      expect(
        _tls(
          ShareLink.parse('tuic://$_uuid:pass@192.0.2.1:443?allow_insecure=true#T')!,
        )['insecure'],
        isTrue,
      );
    });

    test('a no stays a no', () {
      final out = ShareLink.parse('trojan://pass@192.0.2.1:443?allowInsecure=false#T')!;
      expect(_tls(out), isNot(contains('insecure')));
    });
  });

  group('websocket early data', () {
    test('?ed= in the path becomes early data in the protocol header', () {
      final out = ShareLink.parse(
        'vless://$_uuid@192.0.2.1:443?security=tls&type=ws&path=%2Fws%3Fed%3D2560#W',
      )!;
      final transport = out.json['transport']! as Map;
      expect(transport['path'], '/ws');
      expect(transport['max_early_data'], 2560);
      expect(transport['early_data_header_name'], 'Sec-WebSocket-Protocol');
    });

    test('the rest of the query stays in the path', () {
      final out = ShareLink.parse(
        'vless://$_uuid@192.0.2.1:443?security=tls&type=ws&path=%2Fws%3Fed%3D2048%26x%3D1#W',
      )!;
      expect((out.json['transport']! as Map)['path'], '/ws?x=1');
    });

    test('a path without it is left alone', () {
      final out = ShareLink.parse(
        'vless://$_uuid@192.0.2.1:443?security=tls&type=ws&path=%2Fws#W',
      )!;
      final transport = out.json['transport']! as Map;
      expect(transport['path'], '/ws');
      expect(transport, isNot(contains('max_early_data')));
    });
  });

  group('quic transport', () {
    test('over TLS it is read, not refused', () {
      final out = ShareLink.parse('vless://$_uuid@192.0.2.1:443?security=tls&type=quic#Q')!;
      expect(out.problem, isNull);
      expect((out.json['transport']! as Map)['type'], 'quic');
    });

    test('without TLS it is refused', () {
      final out = ShareLink.parse('vless://$_uuid@192.0.2.1:443?type=quic#Q')!;
      expect(out.problem?.code, ServerProblem.transport);
    });

    test('on a server that needs Xray, which dropped it, it is refused', () {
      final out = ShareLink.parse(
        'vless://$_uuid@192.0.2.1:443?security=tls&type=quic&encryption=mlkem768x25519plus.x#Q',
      )!;
      expect(out.problem?.code, ServerProblem.transport);
    });
  });

  group('ECH', () {
    test('a config list in the link becomes a PEM block', () {
      final out = ShareLink.parse(
        'vless://$_uuid@192.0.2.1:443?security=tls&sni=a.example&ech=AEn%2BDQBF#E',
      )!;
      final ech = _tls(out)['ech']! as Map;
      expect(ech['enabled'], isTrue);
      expect(ech['config'], ['-----BEGIN ECH CONFIGS-----\nAEn+DQBF\n-----END ECH CONFIGS-----']);
    });

    test('a name to look it up under drops the DNS server Xray writes after it', () {
      final out = ShareLink.parse(
        'trojan://pass@192.0.2.1:443?ech=cloudflare-ech.com%2Bhttps%3A%2F%2F1.1.1.1%2Fdns-query#E',
      )!;
      expect(_tls(out)['ech'], {'enabled': true, 'query_server_name': 'cloudflare-ech.com'});
    });

    test('REALITY gets none: sing-box refuses the two together', () {
      final out = ShareLink.parse(
        'vless://$_uuid@192.0.2.1:443?security=reality&pbk=abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG'
        '&ech=AEn%2BDQBF#R',
      )!;
      expect(_tls(out), isNot(contains('ech')));
    });

    test('nothing usable, no ECH block', () {
      final out = ShareLink.parse('trojan://pass@192.0.2.1:443?ech=%21%21#E')!;
      expect(_tls(out), isNot(contains('ech')));
    });
  });

  test('tuic reads 0-RTT and disable_sni', () {
    final out = ShareLink.parse('tuic://$_uuid:pass@192.0.2.1:443?reduce_rtt=1&disable_sni=1#T')!;
    expect(out.json['zero_rtt_handshake'], isTrue);
    expect(_tls(out)['disable_sni'], isTrue);
  });

  test('a WireGuard file keeps its reserved bytes', () {
    final out = WireGuardConfig.parse('''
[Interface]
PrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
Address = 172.16.0.2/32
[Peer]
PublicKey = BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=
Endpoint = 192.0.2.1:2408
Reserved = 1, 2, 3
''')!;
    expect((out.json['peers']! as List).single, containsPair('reserved', [1, 2, 3]));
  });

  group('Clash', () {
    String doc(String proxy) => 'proxies:\n$proxy\n';

    test('a WireGuard proxy is imported instead of skipped', () {
      final servers = ClashConfig.parse(
        doc('''
  - name: wg
    type: wireguard
    server: 192.0.2.1
    port: 2408
    ip: 172.16.0.2
    private-key: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
    public-key: BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=
    reserved: [1, 2, 3]
'''),
      );
      final wg = servers.single;
      expect(wg.tag, 'wg');
      expect(wg.type, WireGuardConfig.type);
      expect(wg.amneziaConf, isNull);
      expect((wg.json['peers']! as List).single, containsPair('reserved', [1, 2, 3]));
    });

    test('its AmneziaWG options send it to the AmneziaWG core', () {
      final servers = ClashConfig.parse(
        doc('''
  - name: awg
    type: wireguard
    server: 192.0.2.1
    port: 2408
    ip: 172.16.0.2
    private-key: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
    public-key: BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=
    amnezia-wg-option:
      jc: 4
      jmin: 40
      jmax: 70
'''),
      );
      expect(servers.single.amneziaConf, contains('jc = 4'));
    });

    test('an HTTP/1.1 transport keeps its options', () {
      final servers = ClashConfig.parse(
        doc('''
  - name: v
    type: vmess
    server: 192.0.2.1
    port: 80
    uuid: $_uuid
    cipher: auto
    network: http
    http-opts:
      method: GET
      path: [/a, /b]
      headers:
        Host: [x.example]
'''),
      );
      expect(servers.single.json['transport'], {
        'type': 'http',
        'method': 'GET',
        'path': '/a',
        'host': ['x.example'],
      });
    });
  });

  group('sing-box JSON subscription', () {
    final body = jsonEncode({
      'outbounds': [
        {
          'type': 'selector',
          'tag': 'select',
          'outbounds': ['a', 'b'],
        },
        {
          'type': 'vless',
          'tag': 'a',
          'server': '192.0.2.1',
          'server_port': 443,
          'uuid': _uuid,
          'domain_resolver': 'remote-dns',
        },
        {
          'type': 'shadowsocks',
          'tag': 'b',
          'method': '2022-blake3-aes-128-gcm',
          'password': 'p',
          'detour': 'b-tls',
        },
        {'type': 'shadowtls', 'tag': 'b-tls', 'server': '192.0.2.2', 'server_port': 443},
        {'type': 'trojan', 'tag': 'c', 'server': '192.0.2.3', 'password': 'p', 'detour': 'gone'},
        {'type': 'direct', 'tag': 'direct'},
      ],
    });

    test('every server comes in, not just the first', () {
      final servers = ShareLink.parseSubscription(body);
      expect(servers.map((e) => e.tag), ['a', 'b']);
    });

    test('a detour becomes the chain, and the DNS server it named is dropped', () {
      final servers = ShareLink.parseSubscription(body);
      final a = servers.first;
      expect(a.json, isNot(contains('domain_resolver')));
      final b = servers.last;
      expect(b.json, isNot(contains('detour')));
      expect(b.chain.single['type'], 'shadowtls');
      expect(b.chain.single, isNot(contains('tag')));
    });

    test('the result is a config sing-box can be given', () {
      final servers = ShareLink.parseSubscription(body);
      final config = jsonDecode(const ConfigBuilder().build(servers.last, servers: servers)) as Map;
      final outbounds = (config['outbounds'] as List).cast<Map>();
      final tls = outbounds.firstWhere((o) => o['type'] == 'shadowtls');
      expect(outbounds.firstWhere((o) => o['tag'] == 'b')['detour'], tls['tag']);
    });
  });

  group('Xray finalmask', () {
    test('an old mKCP link gets the masks its fields meant', () {
      final out = ShareLink.parse(
        'vless://$_uuid@192.0.2.1:443?type=kcp&headerType=wechat&seed=s3cret#K',
      )!;
      expect(out.requiresXray, isTrue);
      final stream = _stream(out);
      expect(stream['network'], 'kcp');
      expect(stream['finalmask'], {
        'udp': [
          {
            'type': 'mkcp-legacy',
            'settings': {'header': 'wechat'},
          },
          {
            'type': 'mkcp-legacy',
            'settings': {'value': 's3cret'},
          },
        ],
      });
    });

    test('a plain mKCP link gets the original obfuscation', () {
      final out = ShareLink.parse('vless://$_uuid@192.0.2.1:443?type=mkcp#K')!;
      expect(_stream(out)['finalmask'], {
        'udp': [
          {'type': 'mkcp-legacy', 'settings': <String, Object?>{}},
        ],
      });
    });

    test('fm= goes to Xray as it is', () {
      final mask = {
        'udp': [
          {
            'type': 'xdns',
            'settings': {'domain': 'a.example'},
          },
        ],
      };
      final out = ShareLink.parse(
        'vless://$_uuid@192.0.2.1:443?type=kcp&fm=${Uri.encodeComponent(jsonEncode(mask))}#K',
      )!;
      expect(out.requiresXray, isTrue);
      expect(_stream(out)['finalmask'], mask);
    });
  });

  group('TLS fragment on the sing-box path', () {
    Map<String, Object?> proxyOf(String link) {
      final server = ShareLink.parse(link)!;
      final config = jsonDecode(
        const ConfigBuilder(tlsTricks: TlsTricks(fragment: true)).build(server, servers: [server]),
      ) as Map;
      return (config['outbounds'] as List).cast<Map<String, Object?>>().firstWhere(
        (o) => o['tag'] == server.tag,
      );
    }

    test('a TLS server splits its handshake', () {
      final out = proxyOf('trojan://pass@192.0.2.1:443#T');
      expect((out['tls']! as Map)['fragment'], isTrue);
    });

    test('REALITY and QUIC servers are left as they are', () {
      final reality = proxyOf(
        'vless://$_uuid@192.0.2.1:443?security=reality&pbk=abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG#R',
      );
      expect(reality['tls'], isNot(contains('fragment')));
      final hy2 = proxyOf('hy2://pass@192.0.2.1:443#H');
      expect(hy2['tls'], isNot(contains('fragment')));
      final quic = proxyOf('vless://$_uuid@192.0.2.1:443?security=tls&type=quic#Q');
      expect(quic['tls'], isNot(contains('fragment')));
    });

    test('off, nothing is split', () {
      final server = ShareLink.parse('trojan://pass@192.0.2.1:443#T')!;
      final config = jsonDecode(const ConfigBuilder().build(server, servers: [server])) as Map;
      final out = (config['outbounds'] as List).cast<Map>().firstWhere((o) => o['tag'] == 'T');
      expect(out['tls'], isNot(contains('fragment')));
    });
  });
}
