import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_bank.dart';
import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  const tall = Size(400, 1400);
  const english = {'locale': 'en'};
  const channel = 'bank:a:customer:1';

  Future<void> enter(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.widgetWithText(OutlinedButton, digit));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  /// A phone where this is on, and that was left long ago.
  Future<(FakeBank, MemoryStore)> locked(
    WidgetTester tester,
    FakeBiometrics finger, {
    FakeBank? bank,
    String owner = channel,
  }) async {
    final bank_ = bank ?? (FakeBank()..unlockKey = 'key-1');
    final store = MemoryStore();
    await store.write('quick_unlock', '{"channel":"$owner","key":"key-1"}');
    await store.write('left_at', '2026-01-15T03:00:00Z');
    await pumpBank(
      tester,
      bank: bank_,
      store: store,
      biometrics: finger,
      size: tall,
      saved: english,
    );
    return (bank_, store);
  }

  final lock = find.text('The app is locked');
  final open = find.text('Open with fingerprint or face');

  testWidgets('it is turned on with the finger and the PIN, and off again', (tester) async {
    final bank = FakeBank();
    final store = MemoryStore();
    final finger = FakeBiometrics(matches: false);
    await pumpBank(
      tester,
      bank: bank,
      store: store,
      biometrics: finger,
      location: '/quick-unlock',
      size: tall,
      saved: english,
    );
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(find.textContaining('was not recognized'), findsOneWidget);
    expect(bank.calls, isNot(contains('enable_quick_unlock')));

    finger.matches = true;
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    await enter(tester, '000000');
    expect(bank.unlockKey, isNull);
    expect(find.text('Turned on'), findsNothing);
    await enter(tester, '123456');
    expect(find.text('Turned on'), findsOneWidget);
    expect(await store.read('quick_unlock'), contains(bank.unlockKey!));

    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect(find.text('Turn on'), findsOneWidget);
    expect(bank.unlockKey, isNull);
    expect(await store.read('quick_unlock'), isNull);
  });

  testWidgets('the finger opens the app without the PIN', (tester) async {
    final finger = FakeBiometrics();
    final (bank, _) = await locked(tester, finger);
    expect(lock, findsNothing);
    expect(finger.asked, 1);
    expect(bank.calls, contains('quick_unlock'));
    expect(bank.calls, isNot(contains('check_pin')));
  });

  testWidgets('a finger that does not match leaves the PIN and the button', (tester) async {
    final finger = FakeBiometrics(matches: false);
    final (bank, _) = await locked(tester, finger);
    expect(lock, findsOneWidget);
    // The phone's window opens by itself once, not again and again.
    expect(finger.asked, 1);
    expect(bank.calls, isNot(contains('quick_unlock')));
    finger.matches = true;
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(lock, findsNothing);
  });

  testWidgets('after a new PIN the old key opens nothing and is deleted', (tester) async {
    // The bank's answer to the start was still the old one.
    final (_, store) = await locked(tester, FakeBiometrics(), bank: _ChangedPin());
    expect(lock, findsOneWidget);
    expect(find.textContaining('Your PIN changed'), findsOneWidget);
    expect(open, findsNothing);
    expect(await store.read('quick_unlock'), isNull);
    await enter(tester, '123456');
    expect(lock, findsNothing);
  });

  testWidgets('another person\'s key is never used', (tester) async {
    final finger = FakeBiometrics();
    await locked(tester, finger, owner: 'bank:a:customer:2');
    expect(lock, findsOneWidget);
    expect(open, findsNothing);
    expect(finger.asked, 0);
  });

  testWidgets('without a connection the app stays locked', (tester) async {
    final finger = FakeBiometrics();
    final bank = FakeBank()..unlockKey = 'key-1';
    final store = MemoryStore();
    await store.write('quick_unlock', '{"channel":"$channel","key":"key-1"}');
    // The last start, with a connection, is remembered.
    await pumpBank(tester, bank: bank, store: store, biometrics: finger, saved: english);
    await store.write('left_at', '2026-01-15T03:00:00Z');
    bank.offline = true;
    await pumpBank(
      tester,
      bank: bank,
      store: store,
      biometrics: finger,
      size: tall,
      saved: english,
    );
    expect(lock, findsOneWidget);
    expect(finger.asked, 0);
    expect(
      tester
          .widget<ButtonStyleButton>(
            find.ancestor(of: open, matching: find.bySubtype<OutlinedButton>()),
          )
          .enabled,
      isFalse,
    );
  });

  testWidgets('spending opens into its transactions and changes the month', (tester) async {
    final bank = FakeBank();
    await pumpBank(tester, bank: bank, location: '/activity', size: tall, saved: english);
    await tester.tap(find.text('Spending'));
    await tester.pumpAndSettle();
    expect(find.text('Rp1.254.254.370'), findsOneWidget);
    expect(find.text('The month before Rp9.852.370'), findsOneWidget);
    expect(find.text('This month is not over yet.'), findsOneWidget);
    expect(find.text('Purchase at Kopi Contoh'), findsNothing);
    await tester.tap(find.text('Card purchases'));
    await tester.pumpAndSettle();
    expect(find.text('Purchase at Kopi Contoh'), findsOneWidget);
    // Two of the 61 came along.
    await tester.tap(find.text('Transfers'));
    await tester.pumpAndSettle();
    expect(find.text('Purchase at Kopi Contoh'), findsNothing);
    expect(find.textContaining('The newest 2 transactions'), findsOneWidget);

    await tester.tap(find.byTooltip('Earlier month'));
    await tester.pumpAndSettle();
    expect(find.text('December 2025'), findsOneWidget);
    expect(find.text('This month is not over yet.'), findsNothing);
    expect(find.textContaining('The newest 2 transactions'), findsNothing);
  });
}

/// Customer service reset the PIN after the app had asked who it is.
class _ChangedPin extends FakeBank {
  _ChangedPin() {
    unlockKey = 'key-1';
  }

  @override
  Future<Map<String, dynamic>> call(String function, Map<String, dynamic> args) {
    if (function == 'quick_unlock') unlockKey = null;
    return super.call(function, args);
  }
}
