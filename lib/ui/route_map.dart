import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/exit_ip.dart';
import '../l10n/app_localizations.dart';
import '../main.dart';

/// The markers are country labels, not server locations or a GPS trace.
class RouteMap extends StatelessWidget {
  const RouteMap({super.key});

  static final _earth = rootBundle
      .loadString('assets/earth.json')
      .then((text) => _Earth(jsonDecode(text) as Map<String, dynamic>));

  Future<void> _configure(BuildContext context) async {
    final c = TunnelScope.read(context);
    final l = AppLocalizations.of(context);
    final enabled = c.ipRoute;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.ipRoute),
        content: SingleChildScrollView(child: Text(l.ipRouteBody)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(l.actionCancel)),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(enabled ? l.ipRouteHide : l.ipRouteShow),
          ),
        ],
      ),
    );
    if (context.mounted && confirmed == true) await c.setIpRoute(!enabled);
  }

  @override
  Widget build(BuildContext context) {
    final c = TunnelScope.of(context);
    final l = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final lang = Localizations.localeOf(context).languageCode;
    return RepaintBoundary(
      child: FutureBuilder<_Earth>(
        future: _earth,
        builder: (context, data) => ValueListenableBuilder<ExitIp?>(
          valueListenable: c.exitIp,
          builder: (context, exit, _) {
            final earth = data.data;
            final enabled = c.ipRoute;
            final active = c.status.stage.isActive;
            final from = enabled && active ? earth?.find(c.originCountry, lang) : null;
            final to = enabled && active ? earth?.find(exit?.country, lang) : null;
            final prompt = !enabled
                ? l.ipRouteShow
                : active
                ? l.ipRouteUnavailable
                : l.ipRoute;
            final known = from != null || to != null;
            final label = [
              if (from != null) from.name,
              if (to != null && to != from) to.name,
            ].join(' → ');
            return Semantics(
              button: true,
              label: known ? '${l.ipRoute}, $label' : prompt,
              excludeSemantics: true,
              onTap: () => _configure(context),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () => _configure(context),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (earth != null)
                        CustomPaint(
                          painter: _MapPainter(
                            earth,
                            from,
                            to,
                            scheme,
                            Directionality.of(context),
                            MediaQuery.textScalerOf(context),
                          ),
                        ),
                      if (!known)
                        Center(
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 270),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer,
                              borderRadius: BorderRadius.circular(28),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.route_rounded,
                                  size: 20,
                                  color: scheme.onPrimaryContainer,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    prompt,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.labelLarge
                                        ?.copyWith(color: scheme.onPrimaryContainer),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (known)
                        Align(
                          alignment: AlignmentDirectional.topEnd,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Icon(
                              Icons.layers_outlined,
                              size: 20,
                              color: scheme.onSurfaceVariant,
                            ),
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
}

typedef _Place = ({Offset point, String name});

class _Earth {
  _Earth(Map<String, dynamic> data)
    : languages = (data['languages'] as List).cast<String>(),
      countries = data['countries'] as Map<String, dynamic>,
      rows = (data['rows'] as List).map((r) => (r as List).cast<int>()).toList();

  final List<String> languages;
  final Map<String, dynamic> countries;
  // Runs of land in each latitude row, in units of 1/6 degree from the NW corner.
  final List<List<int>> rows;

  _Place? find(String? code, String language) {
    final record = countries[code] as List?;
    if (record == null) return null;
    final i = math.max(0, languages.indexOf(language));
    return (
      point: Offset((record[0] as num).toDouble(), -(record[1] as num).toDouble()),
      name: record[i + 2] as String,
    );
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter(this.earth, this.from, this.to, this.colors, this.direction, this.scaler);
  final _Earth earth;
  final _Place? from, to;
  final ColorScheme colors;
  final TextDirection direction;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final ink = colors.primary;
    final first = from?.point ?? to?.point ?? const Offset(0, -8);
    final last = to?.point ?? first;
    // Route across the nearest copy of the antimeridian.
    final delta = Offset((last.dx - first.dx + 540) % 360 - 180, last.dy - first.dy);
    final center = first + delta / 2;
    final scale = from == null && to == null
        ? math.min(size.width / 360, size.height / 160)
        : math.min(
            size.width / math.max(20, delta.dx.abs() * 2.25),
            size.height / math.max(6.0, delta.dy.abs() * 1.8),
          );
    final mid = size.center(Offset.zero);
    final a = mid - delta * scale / 2;
    final b = mid + delta * scale / 2;

    // Sample the local asset on a screen-space grid. Work is bounded by the
    // viewport even at the widest zoom.
    final dots = <Offset>[];
    const pitch = 4.6;
    final step = 6 / scale;
    for (double y = 2; y < size.height; y += pitch) {
      final index = ((y - mid.dy) * step + (center.dy + 90) * 6).floor();
      if (index < 0 || index >= earth.rows.length) continue;
      final row = earth.rows[index];
      var j = 0;
      double previous = -1;
      for (double x = 2; x < size.width; x += pitch) {
        final lon = ((x - mid.dx) * step + (center.dx + 180) * 6) % 2160;
        if (lon < previous) j = 0;
        previous = lon;
        while (j < row.length && row[j] <= lon) {
          j++;
        }
        if (j.isOdd) dots.add(Offset(x, y));
      }
    }
    canvas.drawPoints(
      ui.PointMode.points,
      dots,
      Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.45
        ..color = ink.withValues(alpha: .32),
    );
    if (from != null || to != null) {
      final separate = (a - b).distance > 30;
      if (separate) {
        final d = b - a;
        final bend = Offset(-d.dy, d.dx) * .32;
        final control = mid + bend;
        final path = Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(control.dx, control.dy, b.dx, b.dy);
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.6
            ..color = ink,
        );
        final arrow = mid + bend * .5;
        canvas.save();
        canvas.translate(arrow.dx, arrow.dy);
        canvas.rotate(d.direction);
        canvas.drawPath(
          Path()
            ..moveTo(7, 0)
            ..lineTo(-5, 5)
            ..lineTo(-5, -5)
            ..close(),
          Paint()..color = ink,
        );
        canvas.restore();
        _marker(canvas, a, false, from!.name, size, a.dx < b.dx);
      }
      final place = to ?? from!;
      final both = from != null && to != null && from != to;
      _marker(
        canvas,
        b,
        to != null,
        !separate && both ? '${from!.name} → ${to!.name}' : place.name,
        size,
        separate && b.dx <= a.dx,
      );
    }
    canvas.restore();
  }

  void _marker(Canvas c, Offset p, bool exit, String name, Size size, bool left) {
    final col = exit ? colors.primary : colors.onSurface;
    if (exit) {
      c.drawCircle(p, 18, Paint()..color = col.withValues(alpha: .17));
      c.drawCircle(
        p,
        18,
        Paint()
          ..color = col.withValues(alpha: .55)
          ..style = PaintingStyle.stroke,
      );
    }
    c.drawCircle(p, exit ? 9 : 7, Paint()..color = col);
    c.drawCircle(p, exit ? 4.5 : 3.5, Paint()..color = colors.surface);
    final limit = (left ? p.dx : size.width - p.dx) - 34;
    if (limit <= 8) return;
    final text = TextPainter(
      text: TextSpan(
        text: name,
        style: TextStyle(
          fontFamily: 'Roboto',
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: col,
        ),
      ),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: limit);
    final pos = Offset(
      left ? p.dx - text.width - 23 : p.dx + 23,
      (p.dy - text.height / 2).clamp(0, math.max(0.0, size.height - text.height)).toDouble(),
    );
    c.drawRRect(
      RRect.fromRectAndRadius((pos & text.size).inflate(4), const Radius.circular(6)),
      Paint()..color = colors.surface.withValues(alpha: .95),
    );
    text.paint(c, pos);
    text.dispose();
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      from != old.from ||
      to != old.to ||
      old.colors != colors ||
      old.earth != earth ||
      old.scaler != scaler ||
      old.direction != direction;
}
