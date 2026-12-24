import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/config_builder.dart';
import 'package:trefoil/core/profile/outbound.dart';
import 'package:trefoil/core/profile/share_link.dart';

Outbound _ss(String tag) => ShareLink.parse('ss://YWVzLTI1Ni1nY206cGFzcw==@1.2.3.4:8388#$tag')!;

/// The config gives its own outbounds a few fixed tags. A server with one of those
/// names (a custom outbound called "proxy" is common) collided with it, and sing-box
/// refused the whole config.
void main() {
  test('the reserved names are the ones the config builder uses', () {
    expect(Outbound.reservedTags, {
      ConfigBuilder.proxyTag,
      ConfigBuilder.autoTag,
      ConfigBuilder.directTag,
      ConfigBuilder.warpTag,
    });
  });

  test('a server named like a generated outbound is renamed, even when it is first', () {
    final tags = Outbound.withUniqueTags([
      _ss('proxy'),
      _ss('direct'),
      _ss('A'),
      _ss('warp'),
      _ss('auto'),
      _ss('proxy (2)'),
      _ss('proxy'),
    ]).map((e) => e.tag);
    expect(tags, [
      'proxy (3)',
      'direct (2)',
      'A',
      'warp (2)',
      'auto (2)',
      'proxy (2)',
      'proxy (4)',
    ]);
  });

  test('names that only look alike are left alone', () {
    final servers = [_ss('Proxy'), _ss('direct-1'), _ss('my warp')];
    expect(Outbound.withUniqueTags(servers), same(servers));
  });

  test('a renamed "proxy" server builds a config with no repeated tag', () {
    final servers = Outbound.withUniqueTags([_ss('proxy'), _ss('B')]);
    final config = jsonDecode(
      const ConfigBuilder().build(servers.first, servers: servers),
    ) as Map<String, Object?>;
    final tags = [
      for (final o in config['outbounds'] as List) (o as Map)['tag'],
      for (final e in (config['endpoints'] as List?) ?? const []) (e as Map)['tag'],
    ];
    expect(tags.toSet().length, tags.length, reason: '$tags');
    final selector = (config['outbounds'] as List).first as Map;
    expect(selector['tag'], ConfigBuilder.proxyTag);
    expect(selector['default'], 'proxy (2)');
    expect(selector['outbounds'], contains('proxy (2)'));
  });
}
