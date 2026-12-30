import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/features/household_services/service_history.dart';

const _barsHeight = 120.0;

/// Una barra por periodo, con el promedio en línea punteada. Tocar una barra la
/// selecciona; la flecha bajo ella y bajo la comparada dice cómo cambió.
class ServiceHistoryChart extends StatelessWidget {
  const ServiceHistoryChart({
    super.key,
    required this.history,
    required this.selected,
    required this.onSelected,
    required this.money,
  });

  final ServiceHistory history;
  final int selected;
  final ValueChanged<int> onSelected;
  final String Function(num) money;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final periods = history.periods;
    final max = periods.fold<double>(0, (m, p) => p.amount > m ? p.amount : m);
    final previous = history.previousOf(selected);
    final muted = t.labelSmall?.copyWith(color: c.textMuted);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment(
            periods.length == 1 ? 0 : -1 + 2 * selected / (periods.length - 1),
            0,
          ),
          child: ExcludeSemantics(
            child: Text(
              periods[selected].isGap ? 'Sin pago' : money(periods[selected].amount),
              style: t.labelLarge,
            ),
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: _barsHeight,
          child: CustomPaint(
            foregroundPainter: _AverageLine(
              fraction: max == 0 ? 0 : history.average / max,
              color: c.textMuted,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, p) in periods.indexed)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == selected,
                      label: _label(i),
                      onTap: () => onSelected(i),
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: () => onSelected(i),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Container(
                              height: p.isGap || max == 0 ? 2 : _barsHeight * p.amount / max,
                              decoration: BoxDecoration(
                                color: p.isGap
                                    ? c.divider
                                    : (i == selected ? c.accent : c.accentSoft),
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        ExcludeSemantics(
          child: Row(
            children: [
              for (final (i, p) in periods.indexed)
                Expanded(
                  child: Column(
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          monthName(p.month).substring(0, 3),
                          style: i == selected
                              ? muted?.copyWith(color: c.ink, fontWeight: FontWeight.w700)
                              : muted,
                        ),
                      ),
                      SizedBox(
                        height: 16,
                        child: previous != null && (i == selected || p == previous)
                            ? _trendIcon(context, history.trendOf(selected))
                            : null,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (history.canCompare)
          Text('- - Promedio ${money(history.average.round())}',
              textAlign: TextAlign.end, style: muted),
      ],
    );
  }

  String _label(int i) {
    final p = history.periods[i];
    final name = capitalizeFirst(monthName(p.month));
    if (p.isGap) return '$name, sin pago';
    final trend = switch (history.trendOf(i)) {
      Trend.up => ', subió',
      Trend.down => ', bajó',
      Trend.same => ', igual',
      null => '',
    };
    return '$name, ${money(p.amount)}$trend';
  }

  Widget? _trendIcon(BuildContext context, Trend? trend) {
    if (trend == null) return null;
    final (icon, color) = trendStyle(context, trend);
    return Icon(icon, size: 14, color: color);
  }
}

/// Subir el recibo se avisa; bajarlo es bueno.
(IconData, Color) trendStyle(BuildContext context, Trend trend) {
  final c = context.colors;
  return switch (trend) {
    Trend.up => (CupertinoIcons.arrow_up, c.warning),
    Trend.down => (CupertinoIcons.arrow_down, c.positive),
    Trend.same => (CupertinoIcons.equal, c.textMuted),
  };
}

class _AverageLine extends CustomPainter {
  const _AverageLine({required this.fraction, required this.color});

  final double fraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * (1 - fraction);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 8) {
      canvas.drawLine(Offset(x, y), Offset(x + 4, y), paint);
    }
  }

  @override
  bool shouldRepaint(_AverageLine old) => old.fraction != fraction || old.color != color;
}
