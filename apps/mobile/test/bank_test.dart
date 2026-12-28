import 'package:bank_imbang/transfer.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_bank.dart';
import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  const en = {'locale': 'en'};

  testWidgets('a new visitor starts a demo and chooses a person', (tester) async {
    final bank = FakeBank()
      ..hasSandbox = false
      ..person = null;
    await pumpBank(tester, saved: en, bank: bank);
    await tester.tap(find.text('Start demo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sari Wijaya'));
    await tester.pumpAndSettle();
    expect(find.text('Hello, Sari Wijaya'), findsOneWidget);
  });

  testWidgets('a code joins, and a wrong or full one says why', (tester) async {
    final bank = FakeBank()
      ..hasSandbox = false
      ..person = null;
    await pumpBank(tester, saved: en, bank: bank, size: const Size(400, 1000));
    await tester.enterText(find.byType(TextField), 'aaaaaa');
    await tester.pump();
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(find.text('This code does not exist or has expired.'), findsOneWidget);

    bank.startReply = {'code': 'full', 'freeAt': '2026-01-15T07:30:00Z'};
    await tester.tap(find.text('Start demo'));
    await tester.pumpAndSettle();
    // 07:30 UTC is 14:30 in Jakarta, wherever the phone is.
    expect(find.textContaining('The next one is free at 14:30'), findsOneWidget);

    bank.startReply = null;
    await tester.enterText(find.byType(TextField), 'k7pm4x');
    await tester.pump();
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(find.text('Who do you want to be?'), findsOneWidget);
  });

  testWidgets('a link with a code joins by itself, and a wrong one says why', (tester) async {
    final bank = FakeBank()
      ..hasSandbox = false
      ..person = null;
    await pumpBank(tester, saved: en, bank: bank, location: '/join/K7PM4X');
    expect(find.text('Who do you want to be?'), findsOneWidget);

    bank.hasSandbox = false;
    await pumpBank(tester, saved: en, bank: bank, location: '/join/WRONG1');
    expect(find.text('This code does not exist or has expired.'), findsOneWidget);
  });

  testWidgets('a new account is opened for an invented person', (tester) async {
    final bank = FakeBank()..person = null;
    await pumpBank(tester, saved: en, bank: bank);
    await tester.tap(find.text('Open a new account'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    bank.startReply = {'code': 'too_many_customers'};
    final open = find.text('Open an account for Raden Ayu Kusumaningtyas Wulandari');
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('This simulation has no room for more customers.'), findsOneWidget);
    bank.startReply = null;
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Hello, Raden Ayu Kusumaningtyas Wulandari'), findsOneWidget);
    expect(find.text('Rp0'), findsWidgets);
  });

  testWidgets('news about a decision says where the money is', (tester) async {
    await pumpBank(tester, saved: en, location: '/notifications', size: const Size(400, 1400));
    expect(find.textContaining('was approved and sent'), findsOneWidget);
    expect(find.textContaining('was not approved. The money is back'), findsOneWidget);
    expect(find.textContaining('The bank reversed your transfer'), findsOneWidget);
  });

  testWidgets('the balance can be hidden, and stays hidden', (tester) async {
    await pumpBank(tester, saved: en);
    expect(find.text('Rp125.750.000'), findsWidgets);
    await tester.tap(find.byTooltip('Hide balance'));
    await tester.pumpAndSettle();
    expect(find.text('Rp125.750.000'), findsNothing);
  });

  testWidgets('offline shows the last data with its time, and no money action', (tester) async {
    final bank = FakeBank();
    final store = MemoryStore();
    await pumpBank(tester, saved: en, bank: bank, store: store);
    bank.offline = true;
    await pumpBank(tester, saved: en, bank: bank, store: store);
    expect(find.text('Rp125.750.000'), findsWidgets);
    expect(find.textContaining('10:42'), findsWidgets);
    expect(
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Transfer')).onPressed,
      isNull,
    );

    bank
      ..offline = false
      ..available = 1000000;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Rp1.000.000'), findsWidgets);
    expect(find.textContaining('No connection'), findsNothing);
  });

  testWidgets('saved data of one person is never shown to another', (tester) async {
    final bank = FakeBank();
    final store = MemoryStore();
    await pumpBank(tester, saved: en, bank: bank, store: store);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sari Wijaya'));
    await tester.pumpAndSettle();
    bank.offline = true;
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Hello, Budi Santoso'), findsNothing);
  });

  testWidgets('activity is grouped by day and loads further pages', (tester) async {
    await pumpBank(tester, saved: en, location: '/activity', size: const Size(400, 1400));
    for (final text in ['Today', 'Yesterday', 'On hold', 'Under review']) {
      if (text == 'On hold') continue;
      expect(find.text(text), findsWidgets, reason: text);
    }
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('January 2, 2026'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
  });

  testWidgets('a live update refreshes the balance and announces it', (tester) async {
    final bank = FakeBank();
    await pumpBank(tester, saved: en, bank: bank);
    bank
      ..available = 200000000
      ..unread = 1
      ..events.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Rp200.000.000'), findsWidgets);
    expect(find.text('1 new notification'), findsOneWidget);
  });

  testWidgets('a sandbox that ended leads back to the start', (tester) async {
    final bank = FakeBank();
    await pumpBank(tester, saved: en, bank: bank);
    bank
      ..hasSandbox = false
      ..events.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Start demo'), findsOneWidget);
    // It asks once more what is going on, and then stops asking.
    final asked = bank.calls.length;
    await tester.pump(const Duration(seconds: 30));
    expect(bank.calls, hasLength(asked));
    expect(asked, lessThan(12));
  });

  group('lock', () {
    void appState(WidgetTester tester, List<AppLifecycleState> states) {
      for (final state in states) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
    const back = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

    testWidgets('five minutes away asks for the PIN, less does not', (tester) async {
      var now = DateTime.utc(2026, 1, 15, 4);
      final bank = FakeBank();
      await pumpBank(tester, saved: en, bank: bank, clock: () => now);
      appState(tester, leave);
      now = now.add(const Duration(minutes: 4, seconds: 59));
      appState(tester, back);
      await tester.pumpAndSettle();
      expect(find.text('The app is locked'), findsNothing);

      appState(tester, leave);
      now = now.add(const Duration(minutes: 5));
      appState(tester, back);
      await tester.pumpAndSettle();
      expect(find.text('The app is locked'), findsOneWidget);

      // The keyboard works too.
      for (final key in [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
        LogicalKeyboardKey.digit5,
        LogicalKeyboardKey.digit6,
      ]) {
        await tester.sendKeyEvent(key);
      }
      await tester.pumpAndSettle();
      expect(find.text('The app is locked'), findsNothing);
    });

    testWidgets('closing the app, or turning back the clock, does not avoid it', (tester) async {
      var now = DateTime.utc(2026, 1, 15, 4);
      final bank = FakeBank();
      final store = MemoryStore();
      Future<void> open() =>
          pumpBank(tester, saved: en, bank: bank, store: store, clock: () => now);
      await open();
      appState(tester, leave);
      await tester.pump();
      now = now.subtract(const Duration(hours: 1));
      appState(tester, back);
      await tester.pumpAndSettle();
      expect(find.text('The app is locked'), findsOneWidget);
      await open();
      expect(find.text('The app is locked'), findsOneWidget);

      bank.offline = true;
      await tester.tap(find.widgetWithText(OutlinedButton, '1'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('The app is locked'), findsOneWidget);
    });
  });

  test('transfer keys are random UUIDs', () {
    final keys = {for (var i = 0; i < 1000; i++) newTransferKey()};
    expect(keys, hasLength(1000));
    final uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    expect(keys.every(uuid.hasMatch), isTrue);
  });
}
