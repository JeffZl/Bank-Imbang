import 'package:bank_imbang/theme/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  testWidgets('follows the device language', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
    await pumpBank(tester);
    expect(find.text('Activity'), findsOneWidget);
  });

  testWidgets('falls back to Indonesian for other languages', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('fr', 'FR')];
    await pumpBank(tester);
    expect(find.text('Aktivitas'), findsOneWidget);
  });

  testWidgets('a saved language wins over the device', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
    await pumpBank(tester, saved: {'locale': 'zh'});
    expect(find.text('明细'), findsOneWidget);
  });

  testWidgets('changing language and theme applies at once', (tester) async {
    await pumpBank(
      tester,
      saved: {'locale': 'id', 'theme': 'light'},
      location: '/profile',
      size: const Size(360, 1800),
    );
    expect(themeOf(tester).scaffoldBackgroundColor, BankColors.light.background);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsOneWidget);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(themeOf(tester).scaffoldBackgroundColor, BankColors.dark.background);
  });

  testWidgets('every tab opens and always shows SIMULASI', (tester) async {
    await pumpBank(tester, saved: {'locale': 'id'});
    for (final tab in ['Aktivitas', 'QR', 'Kartu', 'Profil', 'Beranda']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      // Home greets the person instead of repeating its name.
      final home = tab == 'Beranda';
      expect(find.text(home ? 'Halo, Budi Santoso' : tab), findsWidgets, reason: tab);
      expect(find.text(tab), findsNWidgets(home ? 1 : 2), reason: tab);
      expect(find.text('SIMULASI'), findsOneWidget);
    }
  });

  testWidgets('phone has a bottom bar, wider screens have a side rail', (tester) async {
    await pumpBank(tester, size: const Size(360, 800), saved: {'locale': 'id'});
    expect(tester.getCenter(find.text('Profil')).dy, greaterThan(700));

    await pumpBank(tester, size: const Size(768, 1024), saved: {'locale': 'id'});
    expect(tester.getCenter(find.text('Profil')).dx, lessThan(96));
  });

  testWidgets('navigation targets are at least 44 px', (tester) async {
    await pumpBank(tester);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });
}
