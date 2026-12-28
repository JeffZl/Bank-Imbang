import 'package:bank_imbang/widgets/pin_pad.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'contrast.dart';
import 'fake_bank.dart';
import 'helpers.dart';

/// Overflow is reported as an exception, so opening and scrolling a screen
/// fails the test if any part does not fit.
void main() {
  setUpAll(loadFonts);

  final screens = <String, ({String location, FakeBank Function() bank})>{
    'start': (location: '/home', bank: () => FakeBank()..hasSandbox = false),
    'person': (location: '/home', bank: () => FakeBank()..person = null),
    'open account': (location: '/open-account', bank: () => FakeBank()..person = null),
    'join link': (location: '/join/aaaaaa', bank: () => FakeBank()..hasSandbox = false),
    'home': (location: '/home', bank: () => FakeBank()..unread = 12),
    'offline': (location: '/home', bank: () => FakeBank()..offline = true),
    'activity': (location: '/activity', bank: FakeBank.new),
    'account': (location: '/account/1', bank: FakeBank.new),
    'account without statements': (
      location: '/account/1',
      bank: () => FakeBank()..hasStatements = false,
    ),
    'slip': (location: '/slip/t1', bank: FakeBank.new),
    'slip on its way': (
      location: '/slip/t1',
      bank: () => FakeBank()
        ..slipStatus = 'processing'
        ..clearing = 'waiting',
    ),
    'slip refused': (
      location: '/slip/t1',
      bank: () => FakeBank()
        ..slipStatus = 'returned'
        ..clearing = 'rejected',
    ),
    'interest': (location: '/slip/j9', bank: FakeBank.new),
    'notifications': (location: '/notifications', bank: FakeBank.new),
    'transfer': (location: '/transfer', bank: FakeBank.new),
    'profile': (location: '/profile', bank: FakeBank.new),
    'qr': (location: '/qr', bank: FakeBank.new),
    'scan': (location: '/scan', bank: FakeBank.new),
    'bills': (location: '/bills', bank: () => FakeBank()..billPaid = true),
    'schedules': (location: '/schedules', bank: FakeBank.new),
    'new schedule': (location: '/schedules/new', bank: FakeBank.new),
    'goals': (location: '/goals', bank: FakeBank.new),
    'no goals': (location: '/goals', bank: () => FakeBank()..hasGoal = false),
    'loans': (location: '/loans', bank: FakeBank.new),
    'no loans': (location: '/loans', bank: () => FakeBank()..hasLoan = false),
    'application under review': (location: '/loans', bank: () => FakeBank()..applied = true),
    'new loan': (location: '/loans/new', bank: FakeBank.new),
    'loan': (location: '/loans/1', bank: FakeBank.new),
    'late loan': (location: '/loans/1', bank: () => FakeBank()..daysLate = 40),
    'loan paid off': (location: '/loans/1', bank: () => FakeBank()..loanStatus = 'paid'),
    'loan written off': (location: '/loans/1', bank: () => FakeBank()..loanStatus = 'written_off'),
    'deposits': (location: '/deposits', bank: FakeBank.new),
    'no deposits': (location: '/deposits', bank: () => FakeBank()..hasDeposit = false),
    'new deposit': (location: '/deposits/new', bank: FakeBank.new),
    'deposit': (location: '/deposits/1', bank: FakeBank.new),
    'frozen deposit': (location: '/deposits/1', bank: () => FakeBank()..depositStatus = 'frozen'),
    'goal': (location: '/goals/1', bank: FakeBank.new),
    'card': (location: '/card', bank: FakeBank.new),
    'card blocked by the bank': (
      location: '/card',
      bank: () =>
          FakeBank()..card = {...FakeBank().card!, 'status': 'blocked', 'blockedBy': 'staff'},
    ),
    'no card': (location: '/card', bank: () => FakeBank()..card = null),
    'purchase': (location: '/card/purchase', bank: FakeBank.new),
    'card limits': (location: '/card/limits', bank: FakeBank.new),
    'unblock card': (location: '/card/unblock', bank: FakeBank.new),
    'daily limit': (location: '/daily-limit', bank: () => FakeBank()..dailyLimit = 1000000),
    'change pin': (location: '/change-pin', bank: () => FakeBank()..pin = '654321'),
    'devices': (location: '/devices', bank: FakeBank.new),
    'spending': (location: '/spending', bank: FakeBank.new),
    'nothing spent': (location: '/spending', bank: () => FakeBank()..hasSpent = false),
    'fingerprint not available': (location: '/quick-unlock', bank: FakeBank.new),
    'new device': (location: '/devices', bank: () => FakeBank()..newDevice = true),
  };

  Future<void> scrollThrough(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      final lists = find.byType(Scrollable);
      if (lists.evaluate().isEmpty) break;
      await tester.drag(lists.first, const Offset(0, -500), warnIfMissed: false);
      await tester.pump();
    }
  }

  for (final MapEntry(key: name, value: screen) in screens.entries) {
    for (final size in const [Size(360, 740), Size(768, 1024), Size(1440, 900)]) {
      for (final locale in ['id', 'en', 'zh']) {
        for (final scale in [1.0, 2.0]) {
          testWidgets('$name fits ${size.width} px, $locale, text x$scale', (tester) async {
            await pumpBank(
              tester,
              size: size,
              saved: {'locale': locale, 'theme': scale == 1 ? 'light' : 'dark'},
              location: screen.location,
              textScale: scale,
              bank: screen.bank(),
            );
            expect(find.text('SIMULASI'), findsWidgets);
            await scrollThrough(tester);
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
    for (final theme in ['light', 'dark']) {
      testWidgets('$name is readable and easy to tap, $theme', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpBank(
          tester,
          saved: {'locale': 'id', 'theme': theme},
          location: screen.location,
          bank: screen.bank(),
          // Tall enough for the longest screen: text cut off by the edge has no contrast to measure.
          size: const Size(400, 2400),
        );
        expect(await tester.runAsync(() => lowContrastTexts(tester)), isEmpty);
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        semantics.dispose();
      });
    }
  }

  for (final (width, scale) in [(360.0, 1.0), (360.0, 2.0), (1440.0, 1.0)]) {
    for (final locale in ['id', 'en', 'zh']) {
      testWidgets('sending to another bank fits $width px, $locale, text x$scale', (tester) async {
        await pumpBank(
          tester,
          size: Size(width, 3000),
          saved: {'locale': locale, 'theme': 'dark'},
          location: '/transfer',
          textScale: scale,
        );
        await tester.tap(find.text('Raden Ayu Kusumaningtyas Wulandari'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '1000000');
        await tester.pump();
        for (var step = 0; step < 2; step++) {
          await tester.tap(find.byType(FilledButton));
          await tester.pumpAndSettle();
        }
        for (final digit in '123456'.split('')) {
          await tester.tap(find.widgetWithText(OutlinedButton, digit));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.text('Rp1.002.500'), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final (width, scale) in [(360.0, 1.0), (360.0, 2.0), (1440.0, 1.0)]) {
    for (final locale in ['id', 'en', 'zh']) {
      testWidgets('the transfer steps fit $width px, $locale, text x$scale', (tester) async {
        await pumpBank(
          tester,
          size: Size(width, 1600),
          saved: {'locale': locale},
          location: '/transfer',
          textScale: scale,
        );
        await tester.tap(find.text('Sari Wijaya'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '50000000');
        await tester.pump();
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        expect(find.byType(PinPad), findsOneWidget);
        for (final digit in '123456'.split('')) {
          await tester.tap(find.widgetWithText(OutlinedButton, digit));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.text('Rp50.000.000'), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
