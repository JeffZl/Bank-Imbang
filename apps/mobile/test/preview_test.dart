import 'package:bank_imbang/widgets/slip.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Overflow is reported as an exception, so scrolling through the whole
/// preview fails the test if any part does not fit.
void main() {
  setUpAll(loadFonts);

  for (final size in const [Size(360, 740), Size(768, 1024), Size(1440, 900)]) {
    for (final locale in ['id', 'en', 'zh']) {
      for (final theme in ['light', 'dark']) {
        for (final scale in [1.0, 2.0]) {
          testWidgets('preview fits ${size.width} px, $locale, $theme, text x$scale', (
            tester,
          ) async {
            await pumpBank(
              tester,
              size: size,
              saved: {'locale': locale, 'theme': theme},
              location: '/profile/preview',
              textScale: scale,
            );
            expect(find.byType(Slip), findsWidgets);
            expect(find.text('Rp50.000.000'), findsWidgets);
            for (var i = 0; i < 12; i++) {
              await tester.drag(find.byType(ListView).last, const Offset(0, -500));
              await tester.pump();
            }
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  }
}
