import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/config_builder.dart';
import 'package:trefoil/core/profile/outbound.dart';
import 'package:trefoil/core/profile/profile_store.dart';
import 'package:trefoil/core/tunnel_channel.dart';
import 'package:trefoil/core/tunnel_controller.dart';
import 'package:trefoil/core/tunnel_status.dart';
import 'package:trefoil/l10n/app_localizations.dart';
import 'package:trefoil/main.dart';
import 'package:trefoil/ui/home_screen.dart';
import 'package:trefoil/ui/servers_screen.dart';
import 'package:trefoil/ui/settings_inbound_screen.dart';
import 'package:trefoil/ui/settings_tls_screen.dart';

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

  TunnelStatus launch = TunnelStatus.disconnected;

  @override
  Future<TunnelStatus> currentStatus() async => launch;

  Future<void> close() async {
    await _status.close();
    await _logs.close();
    await _groups.close();
    await _traffic.close();
  }
}

/// Records what the screens ask for instead of persisting it: a persist awaited
/// under the fake clock never finishes.
class _Controller extends TunnelController {
  _Controller({required super.channel, required super.store});

  final links = <String>[];
  final imported = <String>[];
  final applied = <ConfigBuilder>[];
  final downloads = <bool>[];

  @override
  Future<bool> addFromLink(String link) async {
    links.add(link);
    return true;
  }

  @override
  Future<bool> importSubscription({required String name, required String url}) async {
    imported.add(url);
    return true;
  }

  @override
  Future<void> updateSettings(ConfigBuilder settings) async => applied.add(settings);

  @override
  Future<void> setInsecureDownloads(bool value) async => downloads.add(value);
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  late String? clipboard;
  late List<String> clipboardCalls;

  setUp(() {
    clipboard = null;
    clipboardCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        clipboardCalls.add(call.method);
        switch (call.method) {
          case 'Clipboard.setData':
            clipboard = (call.arguments as Map)['text'] as String?;
          case 'Clipboard.getData':
            return clipboard == null ? null : {'text': clipboard};
        }
        return null;
      },
    );
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  Future<_Controller> mount(
    WidgetTester tester,
    Widget home, {
    ProfileData? seed,
    TunnelStatus? launch,
  }) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('trefoil-risky');
    addTearDown(() => dir.deleteSync(recursive: true));
    final channel = _Channel();
    if (launch != null) channel.launch = launch;
    addTearDown(channel.close);
    final controller = _Controller(
      channel: channel,
      store: ProfileStore(directory: dir),
    );
    addTearDown(controller.dispose);
    await tester.runAsync(() async {
      if (seed != null) await ProfileStore(directory: dir).save(seed);
      await controller.init();
    });
    await tester.pumpWidget(
      TunnelScope(
        controller: controller,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Outbound server(String tag) => Outbound(
    tag: tag,
    type: 'vless',
    json: {'type': 'vless', 'tag': tag, 'server': '203.0.113.7', 'server_port': 443},
  );

  group('the error card on Home', () {
    testWidgets('says it in plain words, keeps the detail, and offers a way out', (tester) async {
      await mount(
        tester,
        HomeScreen(onAddServer: () {}),
        seed: ProfileData(servers: [server('alpha'), server('beta')], selectedTag: 'alpha'),
        // As the service words it: its own sentence, then the core's.
        launch: const TunnelStatus(
          error: 'Could not start the tunnel: dial tcp 203.0.113.7:443: i/o timeout',
        ),
      );

      expect(find.text('Could not start the tunnel'), findsOneWidget);
      expect(find.text('dial tcp 203.0.113.7:443: i/o timeout'), findsOneWidget);
      expect(find.widgetWithText(TextButton, l10n.actionSwitchServer), findsOneWidget);
      expect(find.widgetWithText(TextButton, l10n.navLogs), findsOneWidget);
      // Announced when it appears, not only shown.
      expect(
        find.byWidgetPredicate((w) => w is Semantics && w.properties.liveRegion == true),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, l10n.actionCopy));
      await tester.pumpAndSettle();
      // Whole, as it came: a bug report wants the sentence as well.
      expect(clipboard, 'Could not start the tunnel: dial tcp 203.0.113.7:443: i/o timeout');
      expect(find.text(l10n.copied), findsOneWidget);
    });

    testWidgets('offers no switch when there is nothing to switch to', (tester) async {
      await mount(
        tester,
        HomeScreen(onAddServer: () {}),
        seed: ProfileData(servers: [server('alpha')], selectedTag: 'alpha'),
        // A plain sentence with nothing after it stays whole.
        launch: const TunnelStatus(error: 'VPN permission was revoked'),
      );
      expect(find.text('VPN permission was revoked'), findsOneWidget);
      expect(find.widgetWithText(TextButton, l10n.actionSwitchServer), findsNothing);
      expect(find.widgetWithText(TextButton, l10n.actionCopy), findsOneWidget);
    });
  });

  group('pasting on a first run', () {
    testWidgets('an address becomes a subscription', (tester) async {
      final controller = await mount(tester, HomeScreen(onAddServer: () {}));
      clipboard = '  https://example.com/sub?token=x \n';
      await tester.tap(find.text(l10n.actionPasteLink));
      await tester.pumpAndSettle();
      expect(controller.imported, ['https://example.com/sub?token=x']);
      expect(controller.links, isEmpty);
    });

    testWidgets('anything else is read as server links', (tester) async {
      final controller = await mount(tester, HomeScreen(onAddServer: () {}));
      clipboard = 'vless://a@203.0.113.7:443#one\nvless://b@203.0.113.8:443#two';
      await tester.tap(find.text(l10n.actionPasteLink));
      await tester.pumpAndSettle();
      expect(controller.links, hasLength(1));
      expect(controller.imported, isEmpty);
    });

    testWidgets('an empty clipboard says so and adds nothing', (tester) async {
      final controller = await mount(tester, HomeScreen(onAddServer: () {}));
      await tester.tap(find.text(l10n.actionPasteLink));
      await tester.pumpAndSettle();
      expect(find.text(l10n.errorNotALink), findsOneWidget);
      expect(controller.links, isEmpty);
      expect(controller.imported, isEmpty);
    });

    testWidgets('the clipboard is not read until asked', (tester) async {
      await mount(tester, HomeScreen(onAddServer: () {}));
      expect(clipboardCalls, isNot(contains('Clipboard.getData')));
    });

    testWidgets('the button goes once there is a server', (tester) async {
      await mount(
        tester,
        HomeScreen(onAddServer: () {}),
        seed: ProfileData(servers: [server('alpha')], selectedTag: 'alpha'),
      );
      expect(find.text(l10n.actionPasteLink), findsNothing);
    });
  });

  group('risky switches', () {
    testWidgets('turning off certificate checks is asked first', (tester) async {
      final controller = await mount(tester, const TlsSettingsScreen());
      await tester.tap(find.text(l10n.allowInsecure));
      await tester.pumpAndSettle();
      expect(find.text(l10n.riskTurnOnTitle(l10n.allowInsecure)), findsOneWidget);

      await tester.tap(find.text(l10n.actionCancel));
      await tester.pumpAndSettle();
      expect(controller.applied, isEmpty);

      await tester.tap(find.text(l10n.allowInsecure));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.actionTurnOn));
      await tester.pumpAndSettle();
      expect(controller.applied.single.allowInsecure, isTrue);
    });

    testWidgets('insecure downloads are asked first', (tester) async {
      final controller = await mount(tester, const TlsSettingsScreen());
      await tester.scrollUntilVisible(find.text(l10n.insecureDownloads), 200);
      // Scrolled into view can still mean under the bottom edge's last pixels.
      await tester.ensureVisible(find.text(l10n.insecureDownloads));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.insecureDownloads));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.actionTurnOn));
      await tester.pumpAndSettle();
      expect(controller.downloads, [true]);
    });

    testWidgets('turning a risky switch back off is not asked', (tester) async {
      final controller = await mount(
        tester,
        const TlsSettingsScreen(),
        seed: ProfileData(settings: const ConfigBuilder(allowInsecure: true)),
      );
      await tester.tap(find.text(l10n.allowInsecure));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(controller.applied.single.allowInsecure, isFalse);
    });

    testWidgets('sharing the proxy on the network is asked first', (tester) async {
      final controller = await mount(
        tester,
        const InboundSettingsScreen(),
        // With its login already made: one minted at start is saved unawaited, and
        // that write would outlive the test.
        seed: ProfileData(settings: const ConfigBuilder(mixedPort: 2080).withProxyCredentials()),
      );
      await tester.scrollUntilVisible(find.text(l10n.shareInLocalNetwork), 200);
      await tester.tap(find.text(l10n.shareInLocalNetwork));
      await tester.pumpAndSettle();
      expect(find.text(l10n.riskTurnOnTitle(l10n.shareInLocalNetwork)), findsOneWidget);
      await tester.tap(find.text(l10n.actionTurnOn));
      await tester.pumpAndSettle();
      expect(controller.applied.single.shareInLocalNetwork, isTrue);
    });
  });

  group('the server list', () {
    final many = [for (var i = 0; i < 20; i++) server('s$i')];

    testWidgets('keeps the server in use at the top of a long list', (tester) async {
      await mount(
        tester,
        const ServersScreen(),
        seed: ProfileData(servers: many, selectedTag: 's17'),
      );
      expect(find.text(l10n.serversInUse), findsOneWidget);
      // Visible without scrolling, though its own row is far down.
      expect(find.text('s17'), findsOneWidget);
    });

    testWidgets('does not repeat it on a short list', (tester) async {
      await mount(
        tester,
        const ServersScreen(),
        seed: ProfileData(servers: many.take(3).toList(), selectedTag: 's1'),
      );
      expect(find.text(l10n.serversInUse), findsNothing);
    });
  });
}
