import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/profile_store.dart';
import 'package:trefoil/core/tunnel_channel.dart';
import 'package:trefoil/core/tunnel_controller.dart';
import 'package:trefoil/core/tunnel_status.dart';
import 'package:trefoil/l10n/app_localizations.dart';
import 'package:trefoil/main.dart';
import 'package:trefoil/ui/app_theme.dart';
import 'package:trefoil/ui/connect_button.dart';
import 'package:trefoil/ui/speed_chart.dart';

class _Channel extends TunnelChannel {
  final _status = StreamController<TunnelStatus>.broadcast();
  final _logs = StreamController<List<CoreLogEntry>>.broadcast();
  final _groups = StreamController<List<OutboundGroup>>.broadcast();
  final traffic = StreamController<TrafficSplit>.broadcast();

  @override
  Stream<TunnelStatus> get status => _status.stream;
  @override
  Stream<List<CoreLogEntry>> get logs => _logs.stream;
  @override
  Stream<List<OutboundGroup>> get groups => _groups.stream;
  @override
  Stream<TrafficSplit> get trafficSplit => traffic.stream;
  @override
  Future<TunnelStatus> currentStatus() async => TunnelStatus.disconnected;
}

Widget _app(TunnelController controller, Widget child) => TunnelScope(
  controller: controller,
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: Scaffold(body: child),
  ),
);

void main() {
  late TunnelController controller;
  late _Channel channel;

  setUp(() {
    channel = _Channel();
    controller = TunnelController(
      channel: channel,
      store: ProfileStore(directory: Directory.systemTemp.createTempSync('trefoil_home')),
    );
  });
  tearDown(() => controller.dispose());

  group('connect button', () {
    Future<void> show(WidgetTester tester, TunnelStatus status, {required bool enabled}) =>
        tester.pumpWidget(_app(controller, ConnectButton(status: status, enabled: enabled)));

    testWidgets('offers to cancel only while the attempt can still be called off', (tester) async {
      const starting = TunnelStatus(stage: TunnelStage.starting);
      // Still being prepared: the controller lets a tap through, and it cancels.
      await show(tester, starting, enabled: true);
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      expect(find.byTooltip('Cancel'), findsOneWidget);

      // The core is starting (or stopping): a tap would do nothing, so no X.
      for (final stage in [TunnelStage.starting, TunnelStage.stopping]) {
        await show(tester, TunnelStatus(stage: stage), enabled: false);
        expect(find.byIcon(Icons.close_rounded), findsNothing, reason: '$stage');
        expect(find.byIcon(Icons.power_settings_new_rounded), findsOneWidget, reason: '$stage');
        expect(find.byTooltip('Cancel'), findsNothing, reason: '$stage');
      }
    });

    testWidgets('keeps the power symbol when the tunnel is stalled', (tester) async {
      await tester.pumpWidget(
        _app(
          controller,
          const ConnectButton(
            status: TunnelStatus(stage: TunnelStage.started),
            enabled: true,
            stalled: true,
          ),
        ),
      );
      expect(find.byIcon(Icons.priority_high), findsNothing);
      expect(find.byIcon(Icons.power_settings_new_rounded), findsOneWidget);
      expect(find.byTooltip('Disconnect'), findsOneWidget);
    });
  });

  group('speed chart', () {
    Widget chart({required bool expanded, bool shown = true}) => TickerMode(
      enabled: shown,
      child: SpeedChart(expanded: expanded, onToggle: () {}),
    );

    testWidgets('asks for the proxy/direct split only while it is drawn', (tester) async {
      await tester.pumpWidget(_app(controller, chart(expanded: false)));
      expect(channel.traffic.hasListener, isFalse, reason: 'collapsed');

      await tester.pumpWidget(_app(controller, chart(expanded: true)));
      expect(channel.traffic.hasListener, isTrue, reason: 'expanded');

      await tester.pumpWidget(_app(controller, chart(expanded: true, shown: false)));
      expect(channel.traffic.hasListener, isFalse, reason: 'another tab is showing');

      await tester.pumpWidget(_app(controller, chart(expanded: true)));
      expect(channel.traffic.hasListener, isTrue, reason: 'back on screen');

      await tester.pumpWidget(_app(controller, chart(expanded: false)));
      expect(channel.traffic.hasListener, isFalse, reason: 'collapsed again');
    });
  });

  test('the device palette is offered only where the device has colors', () {
    final device = ColorScheme.fromSeed(seedColor: Colors.teal);
    expect(
      trefoilTheme(AppPalette.system, Brightness.light).extension<DeviceColors>()!.available,
      isFalse,
    );
    expect(
      trefoilTheme(
        AppPalette.system,
        Brightness.light,
        device: device,
      ).extension<DeviceColors>()!.available,
      isTrue,
    );
  });
}
