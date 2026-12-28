import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../theme/theme.dart';

/// Always dark on light, also in dark mode, because cameras expect that.
class QrCodeView extends StatelessWidget {
  const QrCodeView(this.text, {required this.label, super.key});

  final String text;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: label,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: AspectRatio(
        aspectRatio: 1,
        child: CustomPaint(
          painter: _QrPainter(
            QrImage(QrCode.fromData(data: text, errorCorrectLevel: QrErrorCorrectLevel.M)),
            dark: context.colors.codeDark,
            light: context.colors.codeLight,
          ),
        ),
      ),
    ),
  );
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.image, {required this.dark, required this.light});

  /// The empty border that a reader needs, in modules.
  static const _quiet = 4;

  final QrImage image;
  final Color dark;
  final Color light;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / (image.moduleCount + _quiet * 2);
    final squares = Path();
    for (var row = 0; row < image.moduleCount; row++) {
      for (var column = 0; column < image.moduleCount; column++) {
        if (!image.isDark(row, column)) continue;
        squares.addRect(Rect.fromLTWH((column + _quiet) * unit, (row + _quiet) * unit, unit, unit));
      }
    }
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = light)
      // As one shape, so no thin lines show between the squares.
      ..drawPath(squares, Paint()..color = dark);
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image || old.dark != dark;
}
