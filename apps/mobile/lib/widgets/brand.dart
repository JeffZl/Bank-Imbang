import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';

/// Two equal sides meeting at a center line: the slip, reduced to a mark.
class BrandMark extends StatelessWidget {
  const BrandMark({this.size = 24, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size.square(size), painter: _MarkPainter(context.colors.primary)),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / 24;
    final paint = Paint()..color = color;
    for (final (x, y, w, h) in const [(11, 2, 2, 20), (2, 8, 7, 8), (15, 8, 7, 8)]) {
      canvas.drawRect(Rect.fromLTWH(x * unit, y * unit, w * unit, h * unit), paint);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}

/// Shown on every screen. The word stays the same in all languages.
class SimulationLabel extends StatelessWidget {
  const SimulationLabel({super.key});

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final color = context.colors.waiting;
    return Tooltip(
      message: t.simulationNotice,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          border: Border.all(color: color),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          t.simulation,
          style: context.text.bodySmall!.copyWith(color: color, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
