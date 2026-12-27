import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Texts whose letters have less than WCAG AA contrast, measured on the screen
/// itself. Flutter's own guideline measures at 1x, where thin letters blur into
/// the background and fail although their color is fine.
Future<List<String>> lowContrastTexts(WidgetTester tester) async {
  final view = tester.binding.renderViews.first;
  const scale = 3.0;
  final image = await (view.debugLayer! as OffsetLayer).toImage(
    view.paintBounds,
    pixelRatio: scale / tester.view.devicePixelRatio,
  );
  final data = (await image.toByteData())!;
  final screen = Offset.zero & Size(image.width.toDouble(), image.height.toDouble());
  final problems = <String>[];

  for (final element in find.byType(RichText).evaluate()) {
    if (_disabled(element)) continue;
    final box = element.renderObject! as RenderParagraph;
    final text = box.text.toPlainText();
    // Icons are drawn as letters too, but need less contrast.
    if (text.trim().isEmpty || text.runes.every((r) => r >= 0xe000 && r <= 0xf8ff)) continue;
    final area = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
    final rect = Rect.fromLTRB(
      area.left * scale,
      area.top * scale,
      area.right * scale,
      area.bottom * scale,
    ).intersect(screen);
    if (rect.width < 1 || rect.height < 1) continue;

    final counts = <int, int>{};
    for (var y = rect.top.floor(); y < rect.bottom.floor(); y++) {
      for (var x = rect.left.floor(); x < rect.right.floor(); x++) {
        final color = data.getUint32((y * image.width + x) * 4);
        counts[color] = (counts[color] ?? 0) + 1;
      }
    }
    final background = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    final best = counts.keys.map((c) => _contrast(c, background)).reduce((a, b) => a > b ? a : b);
    // One hundredth of tolerance for the letters' smoothed edges.
    if (best < 4.49) problems.add('"$text": ${best.toStringAsFixed(2)}');
  }
  image.dispose();
  return problems;
}

/// WCAG does not ask for contrast on controls that cannot be used.
bool _disabled(Element element) {
  var disabled = false;
  element.visitAncestorElements((ancestor) {
    disabled = switch (ancestor.widget) {
      ButtonStyleButton(:final enabled) => !enabled,
      TextField(:final enabled) => enabled == false,
      ChoiceChip(:final onSelected) => onSelected == null,
      _ => false,
    };
    return !disabled;
  });
  return disabled;
}

double _contrast(int a, int b) {
  final x = _luminance(a), y = _luminance(b);
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

double _luminance(int rgba) =>
    ui.Color.fromARGB(255, rgba >> 24 & 255, rgba >> 16 & 255, rgba >> 8 & 255).computeLuminance();
