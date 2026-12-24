import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/tunnel_status.dart';
import '../l10n/app_localizations.dart';
import '../main.dart';
import 'app_shell.dart';
import 'word_safe_text.dart';

typedef _Reading = ({int ms, int down, int up});

/// The reporting interval can vary during a session. Space samples by elapsed
/// time, and keep the history alive when the chart is collapsed or offstage.
class SpeedChart extends StatefulWidget {
  const SpeedChart({super.key, required this.expanded, required this.onToggle});
  final bool expanded;
  final VoidCallback onToggle;
  @override
  State<SpeedChart> createState() => _SpeedChartState();
}

class _SpeedChartState extends State<SpeedChart> {
  final _clock = Stopwatch()..start();
  final _history = <_Reading>[];
  late final ValueNotifier<TunnelStatus> _telemetry;
  StreamSubscription<TrafficSplit>? _subscription;
  late final AppLifecycleListener _lifecycle;
  TrafficSplit? _split;

  @override
  void initState() {
    super.initState();
    _telemetry = TunnelScope.read(context).telemetry;
    _telemetry.addListener(_sample);
    // Home builds the chart only once connected, by which time the first reading
    // has already gone by.
    _take();
    _lifecycle = AppLifecycleListener(
      onResume: () => _setPaused(false),
      onPause: () => _setPaused(true),
    );
  }

  // The proxy/direct split is drawn only in the expanded chart, and the core works
  // to produce it, so it is asked for only while that chart is on screen.
  bool _paused = false;
  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didUpdateWidget(SpeedChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded != widget.expanded) _sync();
  }

  void _setPaused(bool paused) {
    _paused = paused;
    _sync();
  }

  void _sync() {
    if (widget.expanded && _shown && !_paused) {
      _subscription ??= TunnelScope.read(context).channel.trafficSplit
          .listen((s) => _setSplit(s), onError: (Object _) => _setSplit(null));
    } else if (_subscription != null) {
      _stop();
    }
  }

  void _setSplit(TrafficSplit? value) {
    if (!mounted) return;
    _split = _telemetry.value.stage.isActive ? value : null;
    if (TickerMode.getValuesNotifier(context).value.enabled) setState(() {});
  }

  // Called from the framework's own callbacks, each followed by a build, so no
  // setState here.
  void _stop() {
    _subscription?.cancel();
    _subscription = null;
    _split = null;
  }

  @override
  void dispose() {
    _telemetry.removeListener(_sample);
    _subscription?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _sample() {
    _take();
    if (TickerMode.getValuesNotifier(context).value.enabled) setState(() {});
  }

  void _take() {
    final s = _telemetry.value;
    if (!s.stage.isActive || !s.trafficAvailable) {
      _history.clear();
      _split = null;
    } else {
      final now = _clock.elapsedMilliseconds;
      _history.removeWhere((r) => now - r.ms > 60000);
      if (_history.length >= 120) _history.removeAt(0);
      _history.add((ms: now, down: s.downlink, up: s.uplink));
    }
  }

  @override
  Widget build(BuildContext context) {
    TickerMode.valuesOf(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l = AppLocalizations.of(context);
    final s = _telemetry.value;
    final ready = _history.length >= 2;
    final open = widget.expanded && ready;
    final samples = List<_Reading>.of(_history);
    final peak = samples.fold(0, (int p, e) => math.max(p, math.max(e.down, e.up)));
    final available = s.stage.isActive && s.trafficAvailable;
    final split = available && open ? _split : null;
    final muted = theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant);
    Widget graph({bool? down}) => RepaintBoundary(
      child: CustomPaint(
        painter: _ChartPainter(samples, colors, down),
        size: Size(double.infinity, down == null ? 92 : 22),
      ),
    );
    Widget stat(bool down) {
      final color = down ? colors.primary : colors.tertiary;
      final speed = down ? s.downlink : s.uplink;
      return Expanded(
        child: MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    down ? Icons.south_west_rounded : Icons.north_east_rounded,
                    color: color,
                    size: 16,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      down ? l.download : l.upload,
                      style: theme.textTheme.labelMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  available ? '${formatBytes(speed)}/s' : '—',
                  semanticsLabel: available ? null : l.noReadingYet,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    letterSpacing: -.35,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              // Under the reading rather than beside the label, where it squeezed
              // "Download" to "Downlo…" and had about 20 dp to draw in.
              if (ready && !open) ...[const SizedBox(height: 4), graph(down: down)],
              if (split != null) ...[
                const SizedBox(height: 4),
                _Share(
                  color: colors.primary,
                  label: l.actionProxy,
                  value: '${formatBytes(down ? split.proxyDown : split.proxyUp)}/s',
                ),
                _Share(
                  color: colors.tertiary,
                  label: l.actionDirect,
                  value: '${formatBytes(down ? split.directDown : split.directUp)}/s',
                ),
              ],
              if (available && !ready)
                Text(
                  l.totalTraffic(formatBytes(down ? s.downlinkTotal : s.uplinkTotal)),
                  style: muted,
                ),
            ],
          ),
        ),
      );
    }

    return Material(
      color: colors.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(22),
      child: AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Semantics(
          expanded: ready ? open : null,
          container: true,
          explicitChildNodes: true,
          child: InkWell(
            onTap: ready ? widget.onToggle : null,
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                children: [
                  if (ready) ...[
                    Row(
                      children: [
                        Expanded(
                          child: WordSafeText(l.speedChartTitle, style: theme.textTheme.titleSmall),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            l.speedChartPeak('${formatBytes(peak)}/s'),
                            style: muted,
                            textAlign: TextAlign.end,
                          ),
                        ),
                        const SizedBox(width: 10),
                        CircleAvatar(
                          radius: 14,
                          backgroundColor: colors.primaryContainer,
                          child: Icon(
                            open ? Icons.expand_more : Icons.expand_less,
                            color: colors.onPrimaryContainer,
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      stat(true),
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 12),
                        width: 1,
                        height: 48,
                        color: colors.outlineVariant,
                      ),
                      stat(false),
                    ],
                  ),
                  if (open) ...[
                    const SizedBox(height: 14),
                    graph(),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      textDirection: TextDirection.ltr,
                      children: [
                        Flexible(child: Text(l.speedMinuteAgo, style: muted)),
                        Flexible(child: Text(l.speedNow, style: muted)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 16,
                      runSpacing: 5,
                      children: [
                        for (final down in [true, false])
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                down ? Icons.south_west_rounded : Icons.north_east_rounded,
                                color: down ? colors.primary : colors.tertiary,
                                size: 16,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  l.totalTraffic(
                                    formatBytes(down ? s.downlinkTotal : s.uplinkTotal),
                                  ),
                                  style: theme.textTheme.labelMedium,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChartPainter extends CustomPainter {
  const _ChartPainter(this.data, this.colors, this.down);
  final List<_Reading> data;
  final ColorScheme colors;
  final bool? down;

  @override
  void paint(Canvas canvas, Size size) {
    if (data.length < 2 || size.isEmpty) return;
    final full = down == null;
    if (full) {
      final grid = Paint()
        ..color = colors.outlineVariant
        ..strokeWidth = .7;
      for (int j = 0; j <= 3; j++) {
        final y = size.height * j / 3;
        for (double x = 0; x < size.width; x += 6) {
          canvas.drawLine(Offset(x, y), Offset(x + 3, y), grid);
        }
      }
    }
    final maxSpeed = data.fold<int>(
      65536,
      (p, r) => math.max(
        p,
        down == null
            ? math.max(r.down, r.up)
            : down!
            ? r.down
            : r.up,
      ),
    );
    void plot(bool download) {
      final ink = download ? colors.primary : colors.tertiary;
      final points = <Offset>[];
      void draw() {
        if (points.isEmpty) return;
        final path = Path()..addPolygon(points, false);
        if (full) {
          final area = Path.from(path)
            ..lineTo(points.last.dx, size.height)
            ..lineTo(points.first.dx, size.height)
            ..close();
          canvas.drawPath(area, Paint()..color = ink.withValues(alpha: .10));
        }
        canvas.drawPath(
          path,
          Paint()
            ..color = ink
            ..strokeWidth = full ? 2 : 1.5
            ..strokeJoin = StrokeJoin.round
            ..style = PaintingStyle.stroke,
        );
        points.clear();
      }

      for (int i = 0; i < data.length; i++) {
        final r = data[i];
        if (i > 0 && r.ms - data[i - 1].ms > 15000) draw();
        final x = size.width * (1 - (data.last.ms - r.ms) / 60000);
        final y = size.height * (1 - (download ? r.down : r.up) / maxSpeed);
        points.add(Offset(x, y));
      }
      if (full) canvas.drawCircle(points.last, 3.2, Paint()..color = ink);
      draw();
    }

    if (down != false) plot(true);
    if (down != true) plot(false);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.data != data || old.down != down || old.colors != colors;
}

/// One side of the split. The dot is a shorthand, not the encoding — the label
/// carries the meaning, so this still reads without colour.
class _Share extends StatelessWidget {
  const _Share({required this.color, required this.label, required this.value});

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(label, style: muted, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 4),
          Text(value, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}
