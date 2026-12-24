import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';

import 'l10n/app_localizations.dart';

import 'core/tunnel_controller.dart';
import 'ui/app_shell.dart';
import 'ui/app_theme.dart';

void main() {
  runApp(const TrefoilApp());
}

/// Exposes the single [TunnelController] to the widget tree.
///
/// An [InheritedNotifier] rather than a package: there is exactly one controller and
/// one place it is created, so the ceremony of a DI container would not buy anything.
///
/// [changes] is what dependents are rebuilt by, and defaults to the controller. A
/// tab that is out of sight passes a relay it holds back, so the controller is the
/// same everywhere but only the screens being looked at rebuild (see AppShell).
class TunnelScope extends InheritedNotifier<Listenable> {
  const TunnelScope({
    super.key,
    required this.controller,
    Listenable? changes,
    required super.child,
  }) : super(notifier: changes ?? controller);

  final TunnelController controller;

  static TunnelController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<TunnelScope>();
    assert(scope != null, 'No TunnelScope above this widget');
    return scope!.controller;
  }

  /// For callbacks that only need to *call* the controller. Using this instead of
  /// [of] avoids subscribing the widget to every state change it does not render.
  static TunnelController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TunnelScope>()!.controller;
}

class TrefoilApp extends StatefulWidget {
  const TrefoilApp({super.key});

  @override
  State<TrefoilApp> createState() => _TrefoilAppState();
}

class _TrefoilAppState extends State<TrefoilApp> {
  final TunnelController _controller = TunnelController();
  late final _preferences = Listenable.merge([
    _controller.localeListenable,
    _controller.themeModeListenable,
    _controller.paletteListenable,
  ]);

  @override
  void initState() {
    super.initState();
    _controller.init();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TunnelScope(
      controller: _controller,
      // Connection and traffic updates must not rebuild MaterialApp.
      child: ListenableBuilder(
        listenable: _preferences,
        builder: (context, _) => DynamicColorBuilder(
          builder: (lightDynamic, darkDynamic) => MaterialApp(
            onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
            debugShowCheckedModeBanner: false,
            theme: trefoilTheme(_controller.palette, Brightness.light, device: lightDynamic),
            darkTheme: trefoilTheme(_controller.palette, Brightness.dark, device: darkDynamic),
            themeMode: _controller.themeMode,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: _controller.locale,
            home: const AppShell(),
          ),
        ),
      ),
    );
  }
}
