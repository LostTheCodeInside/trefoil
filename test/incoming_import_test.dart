import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/incoming_import.dart';
import 'package:trefoil/core/profile/profile_store.dart';
import 'package:trefoil/core/tunnel_channel.dart';
import 'package:trefoil/core/tunnel_controller.dart';
import 'package:trefoil/core/tunnel_status.dart';
import 'package:trefoil/l10n/app_localizations.dart';
import 'package:trefoil/main.dart';
import 'package:trefoil/ui/app_shell.dart';

const _vless =
    'vless://11111111-2222-3333-4444-555555555555@203.0.113.10:443'
    '?security=tls&sni=example.com#My server';
const _trojan = 'trojan://pw@203.0.113.11:443#Second';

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

class _Shell extends TunnelController {
  @override
  bool get isLoading => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what arrives', () {
    test('a link on its own goes to the share-link tab', () {
      expect(IncomingImport.classify('  $_trojan\n'), const IncomingLinks(_trojan));
    });

    // What a provider's message in a chat looks like when it is shared whole.
    test('the links are taken out of a message, names with spaces and all', () {
      const message = 'Your servers:\n$_vless\n\nBackup: $_trojan\nThanks for buying!';
      expect(IncomingImport.classify(message), const IncomingLinks('$_vless\n$_trojan'));
    });

    test('an https address in the text is not taken for a link', () {
      const message = 'Panel: https://panel.example/sub\n$_trojan';
      expect(IncomingImport.classify(message), const IncomingLinks(_trojan));
    });

    test('a WireGuard .conf is kept whole', () {
      const conf = '[Interface]\nPrivateKey = x\nAddress = 10.0.0.2/32\n\n[Peer]\nPublicKey = y';
      expect(IncomingImport.classify('\n$conf\n'), const IncomingLinks(conf));
    });

    test('text with nothing in it still opens the sheet, to say so', () {
      expect(IncomingImport.classify('hello there'), const IncomingLinks('hello there'));
    });

    test("sing-box's import link brings its subscription and name", () {
      expect(
        IncomingImport.classify(
          'sing-box://import-remote-profile?url=https%3A%2F%2Fp.example%2Fsub%3Ftoken%3Dabc'
          '#My%20provider',
        ),
        const IncomingSubscription(url: 'https://p.example/sub?token=abc', name: 'My provider'),
      );
    });

    test("Clash's import link brings its subscription and name", () {
      expect(
        IncomingImport.classify(
          'clash://install-config?url=https%3A%2F%2Fp.example%2Fclash&name=Provider',
        ),
        const IncomingSubscription(url: 'https://p.example/clash', name: 'Provider'),
      );
      expect(
        IncomingImport.classify('clashmeta://install-config?url=https%3A%2F%2Fp.example%2Fc'),
        const IncomingSubscription(url: 'https://p.example/c'),
      );
    });

    test('a bare https address is offered as a subscription', () {
      expect(
        IncomingImport.classify('https://p.example/sub/abc'),
        const IncomingSubscription(url: 'https://p.example/sub/abc'),
      );
    });

    // A page can open these links; the address in one is not trusted to be a web one.
    test('an import link that points anywhere but http(s) is ignored', () {
      for (final target in [
        'file%3A%2F%2F%2Fdata%2Fx',
        'javascript%3Aalert(1)',
        '',
        'https%3A%2F%2F',
      ]) {
        expect(
          IncomingImport.classify('clash://install-config?url=$target'),
          isNull,
          reason: target,
        );
      }
      expect(IncomingImport.classify('sing-box://import-remote-profile'), isNull);
    });

    test('nothing, or far too much, is nothing to offer', () {
      expect(IncomingImport.classify('   \n '), isNull);
      expect(IncomingImport.classify('a' * (IncomingImport.maxLength + 1)), isNull);
    });
  });

  group('the platform side', () {
    const name = 'trefoil/incoming';
    late List<String?> waiting;
    late IncomingImports incoming;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() {
      waiting = [];
      incoming = IncomingImports(channel: const MethodChannel(name));
      messenger.setMockMethodCallHandler(const MethodChannel(name), (call) async {
        if (call.method != 'take' || waiting.isEmpty) return null;
        return waiting.removeAt(0);
      });
    });

    tearDown(() => messenger.setMockMethodCallHandler(const MethodChannel(name), null));

    Future<void> arrive(String text) async {
      waiting.add(text);
      await messenger.handlePlatformMessage(
        name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('arrived')),
        (_) {},
      );
      await pumpEventQueue();
    }

    test('the link that opened the app is handed over once someone listens', () async {
      waiting.add(_trojan);
      final got = <IncomingImport>[];
      incoming.listen(got.add);
      await pumpEventQueue();
      expect(got, [const IncomingLinks(_trojan)]);

      await arrive('https://p.example/sub');
      expect(got.last, const IncomingSubscription(url: 'https://p.example/sub'));
    });

    test('a listener that went away gets nothing, and does not cut off its successor', () async {
      final first = <IncomingImport>[];
      final second = <IncomingImport>[];
      void firstListener(IncomingImport item) => first.add(item);
      incoming.listen(firstListener);
      incoming.listen(second.add);
      // The old shell's dispose runs after the new one's initState.
      incoming.stopListening(firstListener);

      await arrive(_trojan);
      expect(first, isEmpty);
      expect(second, [const IncomingLinks(_trojan)]);
    });
  });

  group('adding what was shared', () {
    late Directory dir;
    late _Channel channel;
    late TunnelController controller;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('trefoil-incoming');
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
      dir.deleteSync(recursive: true);
    });

    test('several links, one per line, add one server each', () async {
      expect(await controller.addFromLink('$_vless\n$_trojan'), isTrue);
      expect(controller.servers.map((s) => s.tag), ['My server', 'Second']);
    });

    test('a line that is not a link is left out, the rest still added', () async {
      expect(await controller.addFromLink('$_trojan\nnot a link'), isTrue);
      expect(controller.servers.map((s) => s.tag), ['Second']);
    });

    test('nothing that parses is still refused', () async {
      expect(await controller.addFromLink('one\ntwo'), isFalse);
      expect(controller.servers, isEmpty);
    });
  });

  testWidgets('a shared link opens the add sheet on the Servers tab, filled in', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    const name = 'trefoil/incoming';
    final messenger = tester.binding.defaultBinaryMessenger;
    final waiting = ['clash://install-config?url=https%3A%2F%2Fp.example%2Fsub&name=Provider'];
    messenger.setMockMethodCallHandler(
      const MethodChannel(name),
      (call) async => waiting.isEmpty ? null : waiting.removeAt(0),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel(name), null));

    final controller = _Shell();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      TunnelScope(
        controller: controller,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppShell(incoming: IncomingImports(channel: const MethodChannel(name))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.selectedIndex, 1, reason: 'the Servers tab');
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.widgetWithText(TextField, 'https://p.example/sub'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Provider'), findsOneWidget);
    expect(controller.subscriptions, isEmpty, reason: 'nothing is added until the user says');
  });
}
