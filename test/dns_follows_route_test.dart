import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/config_builder.dart';
import 'package:trefoil/core/profile/routing.dart';
import 'package:trefoil/core/profile/share_link.dart';

void main() {
  final server = ShareLink.parse('ss://YWVzLTI1Ni1nY206cGFzcw==@203.0.113.5:8388#s')!;

  List<Map<String, Object?>> dnsRules(
    RoutingSettings routing, {
    Map<String, String> ruleSetPaths = const {},
    bool fakeDns = false,
  }) {
    final config = jsonDecode(
      ConfigBuilder(
        routing: routing,
        fakeDns: fakeDns,
      ).build(server, servers: [server], ruleSetPaths: ruleSetPaths),
    ) as Map<String, Object?>;
    return [
      for (final rule in (config['dns'] as Map)['rules'] as List)
        (rule as Map).cast<String, Object?>(),
    ];
  }

  test('Direct mode looks names up direct, Global through the proxy', () {
    // Before, every lookup went through the proxy whatever the mode, so with the
    // proxy down Direct mode had no DNS at all.
    final rules = dnsRules(const RoutingSettings());
    expect(rules, [
      {'clash_mode': ConfigBuilder.modeDirect, 'server': ConfigBuilder.dnsDirectTag},
      {'clash_mode': ConfigBuilder.modeGlobal, 'server': ConfigBuilder.dnsRemoteTag},
    ]);
  });

  test('a name routed direct is looked up direct, in the order the route decides', () {
    final rules = dnsRules(
      const RoutingSettings(
        rules: [
          // A proxy rule above a broader direct one wins, as it does in the route.
          RoutingRule(match: RuleMatch.domain, value: 'api.example.cn', action: RuleAction.proxy),
          RoutingRule(
            match: RuleMatch.domainSuffix,
            value: 'example.cn',
            action: RuleAction.direct,
          ),
          RoutingRule(
            match: RuleMatch.domainSuffix,
            value: 'shop.example',
            action: RuleAction.direct,
          ),
          // Neither of these can steer a lookup.
          RoutingRule(match: RuleMatch.ipCidr, value: '198.51.100.0/24', action: RuleAction.direct),
          RoutingRule(match: RuleMatch.domain, value: 'ads.example', action: RuleAction.block),
          // Skipped by the route, so skipped here.
          RoutingRule(
            match: RuleMatch.domain,
            value: 'off.example',
            action: RuleAction.direct,
            enabled: false,
          ),
        ],
        enabledPresets: {'geosite-cn', 'geoip-cn', 'geosite-category-ads-all'},
      ),
      ruleSetPaths: const {
        'geosite-cn': '/data/geosite-cn.srs',
        'geoip-cn': '/data/geoip-cn.srs',
        'geosite-category-ads-all': '/data/ads.srs',
      },
    );
    expect(rules.skip(2), [
      {
        'domain': ['api.example.cn'],
        'server': ConfigBuilder.dnsRemoteTag,
      },
      {
        'domain_suffix': ['example.cn', 'shop.example'],
        'server': ConfigBuilder.dnsDirectTag,
      },
      // The name list only: an IP list is matched after the lookup, and the ad
      // list rejects the connection whichever resolver answered.
      {
        'rule_set': ['geosite-cn'],
        'server': ConfigBuilder.dnsDirectTag,
      },
    ]);
  });

  test('a preset that has not been downloaded is not named', () {
    // sing-box refuses a rule naming a rule set the config does not define.
    final rules = dnsRules(const RoutingSettings(enabledPresets: {'geosite-cn'}));
    expect(rules.where((r) => r.containsKey('rule_set')), isEmpty);
  });

  test('fake addresses still come first', () {
    final rules = dnsRules(const RoutingSettings(), fakeDns: true);
    expect(rules.first['server'], ConfigBuilder.dnsFakeTag);
    expect(rules[1]['clash_mode'], ConfigBuilder.modeDirect);
  });
}
