import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_bank.dart';
import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  Future<void> enter(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.widgetWithText(OutlinedButton, digit));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  const tall = Size(400, 1400);
  const english = {'locale': 'en'};

  testWidgets('a PIN is changed after the old one and the new one twice', (tester) async {
    final bank = FakeBank();
    await pumpBank(tester, bank: bank, location: '/change-pin', size: tall, saved: english);
    expect(find.text('Demo PIN: 123456'), findsOneWidget);
    await enter(tester, '000000');
    expect(find.textContaining('2'), findsWidgets);
    expect(find.text('Enter your current PIN'), findsOneWidget);
    await enter(tester, '123456');
    // The demo PIN is no help when choosing a new one.
    expect(find.text('Demo PIN: 123456'), findsNothing);
    await enter(tester, '123456');
    expect(find.textContaining('same as the old one'), findsOneWidget);
    await enter(tester, '654321');
    await enter(tester, '654322');
    expect(find.textContaining('The two PINs differ'), findsOneWidget);
    await enter(tester, '654321');
    await enter(tester, '654321');
    expect(find.text('Your PIN has changed'), findsOneWidget);
    expect(bank.pin, '654321');
    expect(bank.calls.where((call) => call == 'change_pin'), hasLength(1));
  });

  testWidgets('after a lost answer the app does not claim to know the PIN', (tester) async {
    final bank = FakeBank();
    await pumpBank(tester, bank: bank, location: '/change-pin', size: tall, saved: english);
    await enter(tester, '123456');
    await enter(tester, '654321');
    for (final digit in '65432'.split('')) {
      await tester.tap(find.widgetWithText(OutlinedButton, digit));
      await tester.pump();
    }
    bank.offline = true;
    await tester.tap(find.widgetWithText(OutlinedButton, '1'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Not known yet whether your PIN changed'), findsOneWidget);
    bank.offline = false;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('a reset by customer service brings the demo PIN back on screen', (tester) async {
    final bank = FakeBank()..pin = '654321';
    await pumpBank(tester, bank: bank, location: '/change-pin', size: tall, saved: english);
    expect(find.textContaining('Customer service on the staff website'), findsOneWidget);
    bank
      ..pin = '123456'
      ..events.add('pin');
    await tester.pumpAndSettle();
    expect(find.text('Demo PIN: 123456'), findsOneWidget);
  });

  testWidgets('devices are listed, signed out, and one can be made new', (tester) async {
    final bank = FakeBank();
    await pumpBank(tester, bank: bank, location: '/devices', size: tall, saved: english);
    expect(find.text('This device'), findsOneWidget);
    await tester.tap(find.text('Sign out').first);
    await tester.pumpAndSettle();
    expect(find.text('Android'), findsNothing);
    expect(find.text('Windows'), findsOneWidget);
    await tester.tap(find.text('Simulate a new device'));
    await tester.pumpAndSettle();
    expect(find.textContaining('the bank checks large transfers'), findsOneWidget);
    expect(find.text('Simulate a new device'), findsNothing);
  });

  testWidgets('a device that was signed out asks who you are', (tester) async {
    final bank = FakeBank();
    await pumpBank(tester, bank: bank, size: tall, saved: english);
    bank
      ..person = null
      ..events.add('device');
    await tester.pumpAndSettle();
    expect(find.text('Sari Wijaya'), findsOneWidget);
    expect(find.text('Rp125.750.000'), findsNothing);
  });
}
