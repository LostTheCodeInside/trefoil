import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/exit_ip.dart';
import '../core/profile/config_builder.dart';
import '../core/profile/outbound.dart';
import '../core/tunnel_status.dart';
import '../l10n/app_localizations.dart';
import 'l10n_ext.dart';
import '../main.dart';
import 'motion.dart';
import 'chips.dart';
import 'connect_button.dart';
import 'error_text.dart';
import 'speed_chart.dart';
import 'logs_screen.dart';
import 'route_map.dart';
import 'speed_test_sheet.dart';
import 'word_safe_segments.dart';
import 'word_safe_text.dart';

/// Home keeps the connection controls visible as the traffic chart expands.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onAddServer});
  final VoidCallback onAddServer;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _expanded = false;
  final _traffic = GlobalKey();
  Timer? _scrollDelay;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TunnelScope.of(context).status.stage.isActive) {
      _scrollDelay?.cancel();
      _expanded = false;
    }
  }

  @override
  void dispose() {
    _scrollDelay?.cancel();
    super.dispose();
  }

  void _toggle() {
    _scrollDelay?.cancel();
    setState(() => _expanded = !_expanded);
    if (_expanded) {
      final duration = MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300);
      _scrollDelay = Timer(duration, () {
        if (!mounted || !_expanded) return;
        final target = _traffic.currentContext;
        if (target != null && target.mounted) {
          Scrollable.ensureVisible(
            target,
            duration: duration,
            curve: Curves.easeOutCubic,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = TunnelScope.of(context);
    final l10n = AppLocalizations.of(context);
    final status = controller.status;
    final selected = controller.selected;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final motion = !MediaQuery.disableAnimationsOf(context);
    final open = _expanded && status.stage.isActive;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: scheme.surface,
        titleSpacing: 20,
        title: Row(
          children: [
            Icon(Icons.shield_rounded, color: scheme.primary, size: 27),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                l10n.appTitle,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: l10n.speedTest,
            icon: const Icon(Icons.speed_rounded),
            // Like on Servers: without the tunnel it would measure this phone's own
            // line and show it under the server's name.
            onPressed: status.stage.isActive ? () => showSpeedTest(context) : null,
          ),
          IconButton(
            tooltip: l10n.navLogs,
            icon: const Icon(Icons.receipt_long_outlined),
            onPressed: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const LogsScreen())),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final warning =
                controller.health == TunnelHealth.stalled ||
                selected?.isUsable == false ||
                status.error != null;
            final mapHeight =
                (constraints.maxHeight -
                        (open ? 560 : 414) +
                        (controller.mode == null ? 60 : 0) +
                        (status.stage.isActive ? 0 : 112) -
                        // Every warning card carries a row of actions.
                        (warning ? 174 : 0) -
                        (controller.servers.isEmpty ? 56 : 0))
                    .clamp(112.0, 380.0);
            return SingleChildScrollView(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    children: [
                      AnimatedContainer(
                        curve: Curves.easeOutCubic,
                        duration: motion ? const Duration(milliseconds: 280) : Duration.zero,
                        height: mapHeight,
                        child: const RouteMap(),
                      ),
                      Container(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLow,
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
                        ),
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(child: _StatusLine(status: status)),
                                ConnectButton(
                                  status: status,
                                  enabled: controller.canToggle,
                                  stalled: controller.health == TunnelHealth.stalled,
                                  onEmpty: controller.servers.isEmpty
                                      ? () => _promptForServer(context)
                                      : null,
                                ),
                              ],
                            ),
                            _Health(connected: status.stage.isActive),
                            if (selected != null && !selected.isUsable) ...[
                              const SizedBox(height: 12),
                              _ErrorCard(
                                title: l10n.serverUnusable(
                                  describeProblem(l10n, selected.problem!),
                                ),
                                server: selected,
                              ),
                            ] else if (status.error != null && !status.stage.isActive) ...[
                              const SizedBox(height: 12),
                              _ErrorCard.report(status.error!, server: selected),
                            ],
                            const SizedBox(height: 14),
                            _ServerCard(server: selected, onAdd: widget.onAddServer),
                            // A first run has nothing to connect to. Most people
                            // arrive with a link already copied.
                            if (controller.servers.isEmpty) ...[
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.tonalIcon(
                                  onPressed: () => _paste(context),
                                  icon: const Icon(Icons.content_paste_rounded),
                                  label: Text(l10n.actionPasteLink),
                                ),
                              ),
                            ],
                            if (controller.mode case final mode?) ...[
                              const SizedBox(height: 12),
                              _ModeSelector(mode: mode),
                            ],
                            // Nothing to show before a connection but dashes.
                            if (status.stage.isActive) ...[
                              const SizedBox(height: 18),
                              SpeedChart(key: _traffic, expanded: open, onToggle: _toggle),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Adds what is on the clipboard: a subscription address, or a server link or
  /// config. Read only on the tap, so nothing is looked at without being asked.
  Future<void> _paste(BuildContext context) async {
    final controller = TunnelScope.of(context);
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (text.isEmpty) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.errorNotALink), behavior: SnackBarBehavior.floating),
      );
      return;
    }
    final address = Uri.tryParse(text);
    final subscription =
        !text.contains('\n') &&
        (address?.isScheme('http') == true || address?.isScheme('https') == true);
    if (subscription) {
      await controller.importSubscription(name: '', url: text);
    } else {
      await controller.addFromLink(text);
    }
  }

  void _promptForServer(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.noServersYet),
        behavior: SnackBarBehavior.floating,
        persist: false,
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: l10n.actionAddServer, onPressed: widget.onAddServer),
      ),
    );
  }
}

/// Quick routing mode. Switching is instant — every mode's rules are already in the
/// running config, so nothing needs to be rebuilt or reconnected.
class _ModeSelector extends StatelessWidget {
  const _ModeSelector({required this.mode});

  final String mode;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final labels = {
      ConfigBuilder.modeRule: l10n.modeRule,
      ConfigBuilder.modeGlobal: l10n.modeGlobal,
      ConfigBuilder.modeDirect: l10n.modeDirect,
    };
    const icons = {
      ConfigBuilder.modeRule: Icons.alt_route,
      ConfigBuilder.modeGlobal: Icons.public,
      ConfigBuilder.modeDirect: Icons.arrow_forward,
    };
    void select(String value) {
      final controller = TunnelScope.read(context);
      if (controller.hapticFeedback) HapticFeedback.selectionClick();
      controller.setMode(value);
    }

    final active =
        labels.keys.where((key) => key.toLowerCase() == mode.toLowerCase()).firstOrNull ?? mode;
    return LayoutBuilder(
      builder: (context, box) {
        final style = Theme.of(context).textTheme.labelLarge!.copyWith(fontSize: 13);
        final text = TextPainter(
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        );
        final segment = (box.maxWidth - 8) / labels.length;
        bool withIcons = true, stack = false;
        for (final label in labels.values) {
          text.text = TextSpan(text: label, style: style);
          text.layout();
          if (text.width > segment - 36) withIcons = false;
          if (text.width > segment - 12) stack = true;
        }
        text.dispose();
        if (stack) {
          return Material(
            type: MaterialType.transparency,
            child: WordSafeSegments<String>(
              labels: labels,
              icons: icons,
              selected: active,
              onSelected: select,
              canStack: true,
            ),
          );
        }
        return Material(
          borderRadius: BorderRadius.circular(28),
          color: colors.surfaceContainer,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                for (final item in labels.entries)
                  Expanded(
                    child: Semantics(
                      selected: item.key == active,
                      child: TextButton(
                        onPressed: () => select(item.key),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 40),
                          textStyle: style,
                          foregroundColor: item.key == active
                              ? colors.onPrimary
                              : colors.onSurfaceVariant,
                          backgroundColor: item.key == active ? colors.primary : null,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (withIcons) ...[
                              Icon(icons[item.key], size: 17),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: Text(item.value, maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// What went wrong, and what can be done about it from here.
///
/// A live region, so TalkBack says it when it appears: a failed connect otherwise
/// only changes a colour.
class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.title, required this.server}) : detail = null, report = null;

  /// A failure the service reported. It arrives as one sentence in the user's
  /// language, then the core's own words after the first colon ("Could not start
  /// the tunnel: ..."). The sentence leads; the rest goes smaller underneath, and
  /// the whole message is what gets copied for a bug report.
  _ErrorCard.report(String message, {required this.server})
    : report = message,
      title = _split(message).$1,
      detail = _split(message).$2;

  static (String, String?) _split(String message) {
    final at = RegExp(r': |：').firstMatch(message);
    if (at == null || at.start == 0) return (message, null);
    final rest = message.substring(at.end).trim();
    return (message.substring(0, at.start), rest.isEmpty ? null : rest);
  }

  final String title;

  /// The core's own words, kept for searching and bug reports.
  final String? detail;

  /// The service's message as it came, when this card shows one.
  final String? report;

  /// The server it is about, for picking another.
  final Outbound? server;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final controller = TunnelScope.of(context);
    final detail = this.detail ?? '';
    final report = this.report;
    final action = TextButton.styleFrom(foregroundColor: scheme.onErrorContainer);
    return Semantics(
      liveRegion: true,
      container: true,
      child: Card(
        color: scheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline, color: scheme.onErrorContainer, size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onErrorContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (detail.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            detail,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onErrorContainer,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                alignment: WrapAlignment.end,
                children: [
                  if (controller.servers.length > 1)
                    TextButton(
                      style: action,
                      onPressed: controller.status.stage.isBusy
                          ? null
                          : () => _ServerCard.choose(context, server),
                      child: Text(l10n.actionSwitchServer),
                    ),
                  if (report != null) ...[
                    TextButton(
                      style: action,
                      onPressed: () =>
                          Navigator.of(context)
                              .push(MaterialPageRoute<void>(builder: (_) => const LogsScreen())),
                      child: Text(l10n.navLogs),
                    ),
                    TextButton(
                      style: action,
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        await Clipboard.setData(ClipboardData(text: report));
                        messenger.showSnackBar(
                          SnackBar(content: Text(l10n.copied), behavior: SnackBarBehavior.floating),
                        );
                      },
                      child: Text(l10n.actionCopy),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Stage, and how long it has been that way.
///
/// The clock is driven from a timestamp the service stamps at the moment the tunnel
/// reaches STARTED, not from when this widget was built. The tunnel outlives the app:
/// Android recreates the Activity freely, and a duration measured from the UI's own
/// life would silently restart at zero every time that happened.
class _StatusLine extends StatefulWidget {
  const _StatusLine({required this.status});

  final TunnelStatus status;

  @override
  State<_StatusLine> createState() => _StatusLineState();
}

class _StatusLineState extends State<_StatusLine> {
  Timer? _ticker;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Nothing needs a second hand while the app is in the background; the value is
    // recomputed from the timestamp on resume, so it comes back correct rather than
    // resuming from wherever it was left.
    _lifecycle = AppLifecycleListener(onResume: _sync, onPause: _stop);
    _sync();
  }

  @override
  void didUpdateWidget(_StatusLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status.startedAt != widget.status.startedAt) _sync();
  }

  void _sync() {
    if (widget.status.startedAtTime == null) {
      _stop();
      return;
    }
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      // Not while another tab is showing. [build] depends on TickerMode, and the
      // time is worked out from the start, so it is right the moment it is back.
      if (mounted && TickerMode.getValuesNotifier(context).value.enabled) setState(() {});
    });
  }

  void _stop() {
    _ticker?.cancel();
    _ticker = null;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    TickerMode.valuesOf(context);
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final started = widget.status.startedAtTime;
    final label = widget.status.stage.label(l10n);
    final scheme = theme.colorScheme;
    final color = widget.status.error != null
        ? scheme.error
        : widget.status.stage.isActive
        ? scheme.primary
        : scheme.outline;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.circle, size: 10, color: color),
            const SizedBox(width: 8),
            // Shares the row with the connect button: at the largest font sizes
            // "Tersambung" no longer fits whole and would be split mid-word.
            Flexible(
              child: WordSafeText(
                label,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  letterSpacing: -.45,
                ),
              ),
            ),
          ],
        ),
        if (started != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 18, top: 3),
            child: Text(
              formatUptime(DateTime.now().difference(started)),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );
  }
}

/// `h:mm:ss` once past an hour, `mm:ss` before that.
///
/// Clamped at zero: the start time comes from the device's wall clock, so moving the
/// clock forward while connected can otherwise produce a negative uptime.
String formatUptime(Duration since) {
  final seconds = since.inSeconds < 0 ? 0 : since.inSeconds;
  final minutes = (seconds ~/ 60) % 60;
  final hours = seconds ~/ 3600;
  final rest = seconds % 60;
  final tail = '${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}';
  return hours > 0 ? '$hours:$tail' : tail;
}

/// Says so when the tunnel is up and carrying nothing.
///
/// Also the thing that asks. The core measures nothing on its own, which would leave
/// the moment that matters most, the seconds right after connecting, unmeasured. So
/// this asks once shortly after the tunnel comes up and then keeps asking, but only
/// while someone is actually looking at this screen: a tunnel is expected to run for
/// hours in the background, and a warning nobody can see is not worth a request a
/// minute for all of them. Only the server in use is measured, one handshake, rather
/// than every server in the list.
class _Health extends StatefulWidget {
  const _Health({required this.connected});

  final bool connected;

  @override
  State<_Health> createState() => _HealthState();
}

class _HealthState extends State<_Health> {
  /// Long enough for a working tunnel to have finished coming up, short enough that
  /// a broken one is called out while the user still has their thumb on the screen.
  static const _first = Duration(seconds: 6);
  static const _repeat = Duration(seconds: 45);

  Timer? _initial;
  Timer? _periodic;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _sync, onPause: _stop);
    _sync();
  }

  @override
  void didUpdateWidget(_Health oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.connected != widget.connected) _sync();
  }

  void _sync() {
    if (!widget.connected) {
      _stop();
      return;
    }
    _initial ??= Timer(_first, () {
      _measure();
      _periodic ??= Timer.periodic(_repeat, (_) => _measure());
    });
  }

  void _measure() {
    // Not while another tab is showing: this screen stays mounted under it.
    if (!mounted || !TickerMode.getValuesNotifier(context).value.enabled) return;
    // Declines by itself when the tunnel is down or a test is already running.
    TunnelScope.read(context).checkHealth();
  }

  void _stop() {
    _initial?.cancel();
    _initial = null;
    _periodic?.cancel();
    _periodic = null;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = TunnelScope.of(context);
    if (controller.health != TunnelHealth.stalled) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final scheme = theme.colorScheme;
    // "Nothing is getting through" is the symptom. The core usually logged the cause
    // a second ago, and without it the warning leaves the reader nowhere to go.
    final reason = controller.lastCoreError;

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Card(
        color: scheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, color: scheme.onErrorContainer, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.tunnelStalled,
                      style: theme.textTheme.titleSmall?.copyWith(color: scheme.onErrorContainer),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.tunnelStalledBody,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onErrorContainer),
                    ),
                    if (reason != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        reason,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onErrorContainer.withValues(alpha: 0.75),
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                    // The body names two ways out; both are one tap away here.
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        FilledButton.tonal(
                          onPressed: controller.canToggle ? controller.reconnect : null,
                          child: Text(l10n.actionReconnect),
                        ),
                        if (controller.servers.length > 1)
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: scheme.onErrorContainer),
                            onPressed: () => _ServerCard.choose(context, controller.selected),
                            child: Text(l10n.actionSwitchServer),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerCard extends StatelessWidget {
  const _ServerCard({required this.server, required this.onAdd});
  final Outbound? server;
  final VoidCallback onAdd;

  Future<void> _choose(BuildContext context) => choose(context, server);

  /// The server sheet, also offered by the stalled warning.
  static Future<void> choose(BuildContext context, Outbound? server) async {
    final c = TunnelScope.read(context);
    final l = AppLocalizations.of(context);
    final options = c.servers;
    final choice = await showModalBottomSheet<Outbound>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(l.navServers, style: Theme.of(context).textTheme.titleLarge)),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, i) {
                  final option = options[i];
                  final selected = option.tag == (c.activeTag ?? server?.tag);
                  return ListTile(
                    selected: selected,
                    leading: Icon(selected ? Icons.check_circle_rounded : Icons.dns_outlined),
                    title: Text(option.tag, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(option.displayType.toUpperCase()),
                    trailing: c.latency[option.tag] == null
                        ? null
                        : LatencyChip(item: c.latency[option.tag]!),
                    onTap: () => Navigator.pop(context, option),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    // A subscription could have been refreshed while the sheet was open.
    final current = c.servers.where((o) => o.tag == choice.tag).firstOrNull;
    if (current != null && current.tag != (c.activeTag ?? c.selected?.tag)) {
      await c.switchTo(current);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = TunnelScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = AppLocalizations.of(context);
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: c.servers.isEmpty
            ? onAdd
            : c.status.stage.isBusy
            ? null
            : () => _choose(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 14),
          child: VisibleListenableBuilder(
            listenable: c.groupsChanged,
            builder: (context) {
              final tag = c.activeTag;
              final current = tag == null || tag == server?.tag
                  ? server
                  : c.servers.where((s) => s.tag == tag).firstOrNull ?? server;
              final ping = c.latency[current?.tag];
              return ValueListenableBuilder<ExitIp?>(
                valueListenable: c.exitIp,
                builder: (context, exit, _) {
                  final code = c.ipRoute && exit != null ? exit.country : '';
                  return Row(
                    children: [
                      CircleAvatar(
                        radius: 20,
                        backgroundColor: scheme.primaryContainer,
                        foregroundColor: scheme.onPrimaryContainer,
                        child: code.isNotEmpty
                            ? Text(
                                code,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: scheme.onPrimaryContainer,
                                ),
                              )
                            : Icon(current == null ? Icons.add : Icons.dns_outlined, size: 21),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              current?.tag ??
                                  (c.servers.isEmpty ? l.noServersYet : l.noServerSelected),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                            if (current != null)
                              Text(
                                [
                                  current.displayType.toUpperCase(),
                                  if (c.autoCheckIp && exit != null)
                                    exit.label
                                  else if (current.server.isNotEmpty)
                                    current.server,
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (ping != null && ping.isMeasured) ...[
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 78),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: LatencyChip(item: ping),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      Icon(
                        current == null ? Icons.chevron_right : Icons.expand_more,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
