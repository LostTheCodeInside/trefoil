import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/loopback_auth.dart';
import 'package:trefoil/core/profile/outbound.dart';
import 'package:trefoil/core/profile/profile_store.dart';
import 'package:trefoil/core/tunnel_channel.dart';
import 'package:trefoil/core/tunnel_controller.dart';
import 'package:trefoil/core/tunnel_status.dart';
import 'package:trefoil/l10n/app_localizations.dart';
import 'package:trefoil/main.dart';
import 'package:trefoil/ui/servers_screen.dart';

class _Channel extends TunnelChannel {
  final _status = StreamController<TunnelStatus>.broadcast();
  final _logs = StreamController<List<CoreLogEntry>>.broadcast();
  final _groups = StreamController<List<OutboundGroup>>.broadcast();
  final _traffic = StreamController<TrafficSplit>.broadcast();

  final forgotten = <String>[];
  final validated = <String>[];

  /// What the core says about the next config it is asked to check.
  String? verdict;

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
  Future<void> forgetServerUsage(String tag) async => forgotten.add(tag);

  @override
  Future<String?> validateConfig(String config) async {
    validated.add(config);
    return verdict;
  }

  @override
  Future<bool> prepare() async => true;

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
  }) async {}

  void tick(TunnelStatus value) => _status.add(value);

  Future<void> close() async {
    await _status.close();
    await _logs.close();
    await _groups.close();
    await _traffic.close();
  }
}

/// The sheet's own fields, not the list's search box behind it.
final _sheetFields = find.descendant(
  of: find.byType(BottomSheet),
  matching: find.byType(TextField),
);

const _ss = 'ss://YWVzLTI1Ni1nY206cGFzcw==@1.2.3.4:8388';

void main() {
  group('editServer', () {
    late Directory dir;
    late _Channel channel;
    late TunnelController controller;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('trefoil-edit');
      channel = _Channel();
      controller = TunnelController(
        channel: channel,
        store: ProfileStore(directory: dir),
      );
      await controller.init();
      for (final tag in ['a', 'b', 'c']) {
        await controller.addFromLink('$_ss#$tag');
      }
      await controller.select(controller.servers[1]);
    });

    tearDown(() async {
      controller.dispose();
      await channel.close();
      dir.deleteSync(recursive: true);
    });

    Outbound named(String tag) => controller.servers.firstWhere((s) => s.tag == tag);

    test('a rename keeps the place, the selection and the link', () async {
      expect(await controller.editServer(named('b'), name: 'Tokyo'), isTrue);
      expect(controller.servers.map((s) => s.tag), ['a', 'Tokyo', 'c']);
      expect(controller.selected?.tag, 'Tokyo');
      expect(named('Tokyo').json['tag'], 'Tokyo');
      expect(named('Tokyo').link, '$_ss#b');
      // Nothing about the outbound changed, so there was nothing to check.
      expect(channel.validated, isEmpty);
      expect(channel.forgotten, ['b']);
    });

    Future<void> connect() async {
      // Where the rule sets would go; the store asks the platform for its folder.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => dir.path,
      );
      await controller.connect();
      channel.tick(const TunnelStatus(stage: TunnelStage.started, trafficAvailable: true));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    test('renaming a server the tunnel is running with asks for a reconnect', () async {
      await connect();
      expect(controller.needsReconnect, isFalse);
      // The core knows it only by the old name: it could not be shown as in use,
      // measured or switched to until the config is rebuilt.
      await controller.editServer(named('a'), name: 'Home');
      expect(controller.needsReconnect, isTrue);
      await connect();
      expect(controller.needsReconnect, isFalse);
    });

    test('renaming a server added after connecting says nothing', () async {
      await connect();
      await controller.addFromLink('$_ss#d');
      await controller.editServer(named('d'), name: 'Later');
      expect(controller.needsReconnect, isFalse);
    });

    test('a rename survives a reload', () async {
      await controller.editServer(named('a'), name: 'Home');
      final reloaded = TunnelController(
        channel: channel,
        store: ProfileStore(directory: dir),
      );
      addTearDown(reloaded.dispose);
      await reloaded.init();
      expect(reloaded.servers.map((s) => s.tag), ['Home', 'b', 'c']);
    });

    test('a name another server or the config has is refused', () async {
      expect(controller.nameIsFree('c', named('a')), isFalse);
      expect(controller.nameIsFree('proxy', named('a')), isFalse);
      expect(controller.nameIsFree('a', named('a')), isTrue);
      expect(await controller.editServer(named('a'), name: 'c'), isFalse);
      expect(controller.servers.map((s) => s.tag), ['a', 'b', 'c']);
    });

    test('new JSON the core accepts replaces the server and drops its link', () async {
      final source = jsonEncode({
        'type': 'trojan',
        'server': '192.0.2.9',
        'server_port': 443,
        'password': 'p',
      });
      expect(await controller.editServer(named('b'), name: 'b', source: source), isTrue);
      final edited = named('b');
      expect(edited.type, 'trojan');
      expect(edited.json['server'], '192.0.2.9');
      expect(edited.link, isNull);
      expect(channel.validated, hasLength(1));
      expect(controller.servers.map((s) => s.tag), ['a', 'b', 'c']);
    });

    test('JSON the core rejects changes nothing and says why', () async {
      channel.verdict = 'unknown field "x"';
      final source = jsonEncode({'type': 'trojan', 'server': '192.0.2.9', 'x': 1});
      expect(await controller.editServer(named('b'), name: 'b', source: source), isFalse);
      expect(named('b').type, 'shadowsocks');
      expect(controller.takeActionError(), isNotNull);
    });

    test('text that is not JSON is refused before the core is asked', () async {
      expect(await controller.editServer(named('b'), name: 'b', source: '{nope'), isFalse);
      expect(channel.validated, isEmpty);
      expect(controller.takeActionError(), isNotNull);
    });
  });

  group('edit sheet', () {
    late _Controller controller;
    final l10n = lookupAppLocalizations(const Locale('en'));

    setUp(() => controller = _Controller());
    tearDown(() => controller.dispose());

    Future<void> open(WidgetTester tester, Outbound server) async {
      controller.list = [server];
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        TunnelScope(
          controller: controller,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: ServersScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.actionEdit));
      await tester.pumpAndSettle();
    }

    testWidgets('a hysteria2 server can turn off the Chrome-like handshake', (tester) async {
      await open(
        tester,
        const Outbound(
          tag: 'H',
          type: 'hysteria2',
          json: {'type': 'hysteria2', 'tag': 'H', 'server': '192.0.2.1', 'password': 'p'},
        ),
      );
      expect(find.text(l10n.editServerTitle), findsOneWidget);
      // Shown without its tag: the name field above is where that lives.
      final field = tester.widget<TextField>(_sheetFields.last);
      expect(field.controller!.text, isNot(contains('"tag"')));

      await tester.tap(find.text(l10n.hy2ChromeParrot));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.actionSave));
      await tester.pumpAndSettle();

      expect(controller.edits.single.name, 'H');
      final saved = jsonDecode(controller.edits.single.source!) as Map;
      expect(saved['disable_chrome_parrot'], isTrue);
      expect(find.text(l10n.editServerTitle), findsNothing);
    });

    testWidgets('saving unchanged sends no JSON at all', (tester) async {
      await open(
        tester,
        const Outbound(
          tag: 'T',
          type: 'trojan',
          json: {'type': 'trojan', 'tag': 'T', 'server': '192.0.2.1', 'password': 'p'},
        ),
      );
      expect(find.text(l10n.hy2ChromeParrot), findsNothing);
      await tester.enterText(_sheetFields.first, 'Renamed');
      await tester.tap(find.text(l10n.actionSave));
      await tester.pumpAndSettle();
      expect(controller.edits.single.name, 'Renamed');
      expect(controller.edits.single.source, isNull);
    });

    testWidgets('a server behind Xray offers only its name', (tester) async {
      await open(
        tester,
        const Outbound(
          tag: 'X',
          type: 'vless',
          json: {'type': 'vless', 'tag': 'X', 'server': '192.0.2.1'},
          requiresXray: true,
          link: 'vless://x@192.0.2.1:443?type=xhttp#X',
        ),
      );
      expect(find.text(l10n.editNameOnly), findsOneWidget);
      expect(_sheetFields, findsOneWidget);
    });

    testWidgets('a taken name is caught in the sheet', (tester) async {
      await open(
        tester,
        const Outbound(
          tag: 'T',
          type: 'trojan',
          json: {'type': 'trojan', 'tag': 'T', 'server': '192.0.2.1', 'password': 'p'},
        ),
      );
      await tester.enterText(_sheetFields.first, 'proxy');
      await tester.tap(find.text(l10n.actionSave));
      await tester.pumpAndSettle();
      expect(find.text(l10n.nameTaken), findsOneWidget);
      expect(controller.edits, isEmpty);
    });
  });
}

class _Controller extends TunnelController {
  List<Outbound> list = const [];
  final edits = <({String name, String? source})>[];

  @override
  List<Outbound> get servers => list;

  @override
  Future<bool> editServer(Outbound original, {required String name, String? source}) async {
    edits.add((name: name, source: source));
    return true;
  }
}
