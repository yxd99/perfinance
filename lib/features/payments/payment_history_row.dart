import 'package:flutter/material.dart';
import 'package:perfinance/core/theme/app_theme.dart';

/// De dónde salió un pago, como se lee en el historial. [accounts] es null
/// mientras cargan las cuentas.
String? paymentSourceText(String? methodId, Map<String, String>? accounts) {
  if (methodId == null) return 'Sin cuenta';
  if (accounts == null) return null;
  final name = accounts[methodId];
  return name == null ? 'Cuenta eliminada' : 'desde $name';
}

/// Marca de «Sin cuenta»: el billete en línea punteada.
class NoAccountChip extends StatelessWidget {
  const NoAccountChip({super.key});

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: CustomPaint(size: const Size(22, 14), painter: _DashedNotePainter(context.colors.textMuted)),
    );
  }
}

class _DashedNotePainter extends CustomPainter {
  const _DashedNotePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(0.75), const Radius.circular(3)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final metric in outline.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 6) {
        canvas.drawPath(metric.extractPath(at, at + 3.5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedNotePainter old) => old.color != color;
}

/// Fila de un pago en el historial de una tarjeta o de una deuda.
class PaymentHistoryRow extends StatelessWidget {
  const PaymentHistoryRow({
    super.key,
    required this.chip,
    required this.title,
    this.subtitle,
    this.amount,
    this.onTap,
    required this.trailing,
  });

  /// Billete de la cuenta; null deja el espacio en blanco.
  final Widget? chip;
  final Widget title;
  final String? subtitle;
  final Widget? amount;

  /// Tocar la fila edita el pago.
  final VoidCallback? onTap;

  /// Botón de acciones de la fila.
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
      child: Row(
        children: [
          SizedBox(width: 22, child: chip),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                title,
                if (subtitle != null) Text(subtitle!, style: t.bodySmall?.copyWith(color: c.textMuted)),
              ],
            ),
          ),
          if (amount != null) ...[const SizedBox(width: 8), amount!],
        ],
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(
        children: [
          Expanded(
            child: onTap == null
                ? content
                : Semantics(
                    button: true,
                    onTapHint: 'editar el pago',
                    child: InkWell(onTap: onTap, child: content),
                  ),
          ),
          trailing,
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}
