import 'dart:async';

import 'package:bank_imbang/widgets/slip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_bank.dart';
import 'helpers.dart';

/// The most important promise of the app: a lost connection never sends money
/// twice, and the app never guesses.
void main() {
  setUpAll(loadFonts);

  const start = 125750000;

  Future<void> openPin(WidgetTester tester, {String amount = '150000'}) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Transfer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sari Wijaya').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, amount);
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Send Rp'));
    await tester.pumpAndSettle();
  }

  Future<void> enterPin(WidgetTester tester, [String pin = '123456']) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.widgetWithText(OutlinedButton, digit));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> open(WidgetTester tester, FakeBank bank, [MemoryStore? store]) => pumpBank(
    tester,
    saved: {'locale': 'en'},
    bank: bank,
    store: store,
    size: const Size(400, 1200),
  );

  testWidgets('a decision shows on the result that is still open', (tester) async {
    const outcomes = {
      'completed': 'Transfer complete',
      'rejected': 'Transfer not approved',
      'expired': 'Transfer expired',
      'returned': 'Transfer reversed by the bank',
    };
    for (final MapEntry(key: status, value: title) in outcomes.entries) {
      final bank = FakeBank()..slipStatus = 'held';
      await open(tester, bank);
      await openPin(tester, amount: '50000000');
      await enterPin(tester);
      await tester.pumpAndSettle();
      expect(find.text('Transfer under review'), findsOneWidget);
      bank
        ..slipStatus = status
        ..unread = 1
        ..events.add(null);
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.text('Transfer under review'), findsNothing);
      expect(
        find.text('The money is back in your balance.'),
        status == 'completed' ? findsNothing : findsOneWidget,
      );
      // The notice about it leaves by itself, so it never keeps covering a button.
      expect(find.text('1 new notification'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('1 new notification'), findsNothing);
    }
  });

  testWidgets('a transfer shows every detail before the PIN, and the slip after', (tester) async {
    final bank = FakeBank()..slipStatus = 'held';
    await open(tester, bank);
    await tester.tap(find.widgetWithText(FilledButton, 'Transfer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1058568088');
    await tester.pump();
    await tester.tap(find.text('Check'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '50000000');
    await tester.pump();
    expect(find.text('50.000.000'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    for (final text in ['Sari Wijaya', '1058568088', 'Bank Imbang', 'Free', 'Total', 'Arrives']) {
      expect(find.text(text), findsWidgets, reason: text);
    }
    expect(find.text('After a supervisor approves'), findsWidgets);
    expect(bank.sent, isEmpty);

    await tester.tap(find.text('Send Rp50.000.000'));
    await tester.pumpAndSettle();
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(find.text('Transfer under review'), findsOneWidget);
    expect(find.byType(Slip), findsOneWidget);
    expect(bank.sent, hasLength(1));

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Hello, Budi Santoso'), findsOneWidget);
    expect(find.text('Rp75.750.000'), findsWidgets);
  });

  testWidgets('to another bank: the fee is shown first, then its answer arrives live', (
    tester,
  ) async {
    const endings = {
      'accepted': ('completed', 'Transfer complete', null),
      'rejected': (
        'returned',
        'Refused by the other bank',
        'Rp1.002.500, fee included, is back in your balance.',
      ),
    };
    for (final MapEntry(key: answer, value: (status, title, body)) in endings.entries) {
      final bank = FakeBank();
      await open(tester, bank);
      await tester.tap(find.widgetWithText(FilledButton, 'Transfer'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Accepted within seconds'));
      await tester.tap(find.text('Accepted within seconds'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Fee Rp2.500. Within seconds.'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '1000000');
      await tester.pump();
      await tester.ensureVisible(find.text('Continue'));
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      for (final text in ['Okta Rahayu', 'Bank Sungai', 'Instant', 'Rp2.500', 'Rp1.002.500']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      await tester.tap(find.text('Send Rp1.000.000'));
      await tester.pumpAndSettle();
      await enterPin(tester);
      await tester.pumpAndSettle();
      expect(bank.sent.single, containsPair('p_bank', 'sungai'));
      expect(bank.sent.single, containsPair('p_kind', 'instant'));
      expect(find.text('Transfer in progress'), findsOneWidget);
      expect(find.textContaining('no need to send it again'), findsOneWidget);

      bank
        ..slipStatus = status
        ..clearing = answer
        ..events.add(null);
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.text('Transfer in progress'), findsNothing);
      if (body != null) expect(find.text(body), findsOneWidget);
    }
  });

  testWidgets('a number is checked at its own bank, and hours are explained', (tester) async {
    final bank = FakeBank();
    await open(tester, bank);
    await tester.tap(find.widgetWithText(FilledButton, 'Transfer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '7100000012');
    await tester.pump();
    await tester.tap(find.text('Check'));
    await tester.pumpAndSettle();
    expect(find.text('This account number is wrong. Check the digits.'), findsOneWidget);
    await tester.tap(find.text('Bank Imbang').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bank Sungai').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Large value'));
    await tester.enterText(find.byType(TextField).first, '100000000');
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('from 08:00 to 16:00 WIB'), findsOneWidget);
    expect(bank.sent, isEmpty);
  });

  testWidgets('a lost answer from another bank transfer is settled, never sent again', (
    tester,
  ) async {
    final bank = FakeBank()..fault = Fault.answerLost;
    await open(tester, bank);
    await tester.tap(find.widgetWithText(FilledButton, 'Transfer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Raden Ayu Kusumaningtyas Wulandari'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000000');
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send Rp1.000.000'));
    await tester.pumpAndSettle();
    await enterPin(tester);
    expect(find.text('Status not known yet'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Transfer in progress'), findsOneWidget);
    expect(bank.sent, hasLength(1));
    expect(bank.available, start - 1002500);
  });

  testWidgets('the answer is lost: the app finds out that the money moved, once', (tester) async {
    final bank = FakeBank()..fault = .answerLost;
    await open(tester, bank);
    await openPin(tester);
    bank.offline = false;
    await enterPin(tester);
    expect(find.text('Status not known yet'), findsOneWidget);
    // Nothing here offers to send again.
    expect(find.textContaining('Send'), findsNothing);
    expect(find.text('Try again'), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Transfer complete'), findsOneWidget);
    expect(bank.sent, hasLength(1));
    expect(bank.available, start - 150000);
  });

  testWidgets('the request is lost: the app proves it, and says no money left', (tester) async {
    final bank = FakeBank()..fault = .requestLost;
    await open(tester, bank);
    await openPin(tester);
    await enterPin(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Transfer not sent'), findsOneWidget);
    expect(find.textContaining('No money left your account'), findsOneWidget);
    expect(bank.available, start);
  });

  testWidgets('a request that arrives after it was settled moves nothing', (tester) async {
    final bank = FakeBank()..fault = .late;
    await open(tester, bank);
    await openPin(tester);
    await enterPin(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Transfer not sent'), findsOneWidget);
    expect(bank.deliverLate(), {'code': 'not_sent'});
    expect(bank.available, start);
  });

  testWidgets('a long outage blocks new transfers until the result is known', (tester) async {
    final bank = FakeBank()..fault = .answerLost;
    await open(tester, bank);
    await openPin(tester);
    await enterPin(tester);
    bank.offline = true;
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Status not known yet'), findsOneWidget);
    expect(find.textContaining('No connection'), findsWidgets);

    // Leaving keeps it visible at home, and the transfer button stays off.
    await tester.tap(find.byTooltip('Back'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Status not known yet'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Transfer')).onPressed,
      isNull,
    );

    bank.offline = false;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Transfer complete'), findsOneWidget);
    expect(bank.sent, hasLength(1));
  });

  testWidgets('closing the app in the middle loses nothing', (tester) async {
    final bank = FakeBank()..fault = .answerLost;
    final store = MemoryStore();
    await open(tester, bank, store);
    await openPin(tester);
    await enterPin(tester);
    bank.offline = true;
    await tester.pump(const Duration(seconds: 3));

    // Start again, still without a connection.
    await open(tester, bank, store);
    expect(find.text('Status not known yet'), findsOneWidget);
    expect(find.text('Hello, Budi Santoso'), findsOneWidget, reason: 'the last known data');

    bank.offline = false;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Transfer complete'), findsOneWidget);
    expect(bank.sent, hasLength(1));
    expect(bank.available, start - 150000);

    // And the next start is clean.
    await open(tester, bank, store);
    expect(find.text('Status not known yet'), findsNothing);
  });

  testWidgets('nothing is sent when the key cannot be saved first', (tester) async {
    final bank = FakeBank();
    final store = MemoryStore();
    await open(tester, bank, store);
    await openPin(tester);
    store.broken = true;
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(bank.calls, isNot(contains('request_transfer')));
    expect(find.text('The request failed. Nothing has changed.'), findsOneWidget);
  });

  testWidgets('the answer is shown even when the device cannot save any more', (tester) async {
    final bank = FakeBank()..gate = Completer();
    final store = MemoryStore();
    await open(tester, bank, store);
    await openPin(tester);
    await enterPin(tester);
    expect(find.text('Sending Rp150.000'), findsOneWidget);
    store.broken = true;
    bank.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Transfer complete'), findsOneWidget);
  });

  testWidgets('an answer from the old sandbox never appears in the new one', (tester) async {
    final bank = FakeBank()..gate = Completer();
    await open(tester, bank);
    await openPin(tester);
    await enterPin(tester);
    // Staff start the sandbox over while the transfer is on its way.
    bank
      ..bank = 'bank:b'
      ..events.add(null);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    bank.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Transfer complete'), findsNothing);
    expect(find.textContaining('Sending'), findsNothing);
  });

  testWidgets('a wrong PIN can be corrected and keeps the same key', (tester) async {
    final bank = FakeBank();
    await open(tester, bank);
    await openPin(tester);
    await enterPin(tester, '111111');
    await tester.pumpAndSettle();
    expect(find.text('Wrong PIN. 2 attempts left.'), findsOneWidget);
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(find.text('Transfer complete'), findsOneWidget);
    expect(bank.sent, hasLength(1));
  });

  testWidgets('another person never sees an unfinished transfer', (tester) async {
    final bank = FakeBank()..fault = .answerLost;
    final store = MemoryStore();
    await open(tester, bank, store);
    await openPin(tester);
    await enterPin(tester);
    bank.person = 2;
    await open(tester, bank, store);
    expect(find.text('Status not known yet'), findsNothing);
    bank.person = 1;
    await open(tester, bank, store);
    await tester.pumpAndSettle();
    expect(find.text('Transfer complete'), findsOneWidget);
  });
}
