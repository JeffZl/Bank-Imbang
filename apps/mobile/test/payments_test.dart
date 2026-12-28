import 'package:bank_imbang/widgets/qr_code.dart';
import 'package:bank_imbang/widgets/slip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_bank.dart';
import 'helpers.dart';

/// Bills, QR, goals, the card, and schedules make the same promise as a
/// transfer: a lost connection never pays twice, and the app never guesses.
void main() {
  setUpAll(loadFonts);

  const start = 125750000;

  Future<void> open(WidgetTester tester, FakeBank bank, String location, [MemoryStore? store]) =>
      pumpBank(
        tester,
        saved: {'locale': 'en'},
        bank: bank,
        store: store,
        location: location,
        size: const Size(420, 2200),
      );

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> enterPin(WidgetTester tester, [String pin = '123456']) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.widgetWithText(OutlinedButton, digit));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// Every way to pay, up to the moment the request goes out.
  final ways =
      <
        String,
        ({String location, Future<void> Function(WidgetTester) send, int cost, String done})
      >{
        'a bill': (
          location: '/bills',
          send: (tester) async {
            await tap(tester, find.text('Listrik Contoh'));
            await tap(tester, find.text('Pay Rp201.500'));
            await enterPin(tester);
          },
          cost: 201500,
          done: 'Payment complete',
        ),
        'phone credit': (
          location: '/bills',
          send: (tester) async {
            await tap(tester, find.text('Rp50.000'));
            await tap(tester, find.text('Pay Rp50.000'));
            await enterPin(tester);
          },
          cost: 50000,
          done: 'Payment complete',
        ),
        'a scanned code': (
          location: '/scan',
          send: (tester) async {
            await tap(tester, find.text('CAMERA'));
            await tap(tester, find.text('Continue'));
            await tap(tester, find.text('Send Rp75.000'));
            await enterPin(tester);
          },
          cost: 75000,
          done: 'Transfer complete',
        ),
        'a goal': (
          location: '/goals/1',
          send: (tester) async {
            await tap(tester, find.widgetWithText(FilledButton, 'Put aside'));
            await tester.enterText(find.byType(TextField), '300000');
            await tester.pump();
            await tap(tester, find.text('Continue'));
            await tap(tester, find.text('Put aside Rp300.000'));
            await enterPin(tester);
          },
          cost: 300000,
          done: 'Money put aside',
        ),
        'a deposit': (
          location: '/deposits/new',
          send: (tester) async {
            await tester.enterText(find.byType(TextField), '10000000');
            await tester.pump();
            await tap(tester, find.textContaining('3 months'));
            await tap(tester, find.text('Continue'));
            await tap(tester, find.text('Open deposit of Rp10.000.000'));
            await enterPin(tester);
          },
          cost: 10000000,
          done: 'Deposit opened',
        ),
        'leaving a deposit': (
          location: '/deposits/1',
          send: (tester) async {
            await tap(tester, find.text('Withdraw early'));
            await tap(tester, find.text('Withdraw Rp9.950.000'));
            await enterPin(tester);
          },
          cost: -9950000,
          done: 'Deposit paid out',
        ),
        'an installment': (
          location: '/loans/1',
          send: (tester) async {
            await tap(tester, find.text('Pay installment of Rp1.066.185'));
            await tap(tester, find.text('Pay installment of Rp1.066.185'));
            await enterPin(tester);
          },
          cost: 1066185,
          done: 'Installment paid',
        ),
        'paying off a loan': (
          location: '/loans/1',
          send: (tester) async {
            await tap(tester, find.text('Pay off everything'));
            await tap(tester, find.text('Pay off with Rp11.107.301'));
            await enterPin(tester);
          },
          cost: 11107301,
          done: 'Loan paid off',
        ),
        'a purchase': (
          location: '/card/purchase',
          send: (tester) async {
            await tap(tester, find.text('Kopi Contoh'));
            await tester.tap(find.text('Pay Rp38.000'));
            await tester.pump(const Duration(milliseconds: 100));
          },
          cost: 38000,
          done: 'Purchase complete',
        ),
      };

  for (final MapEntry(key: name, value: way) in ways.entries) {
    testWidgets('$name shows its slip', (tester) async {
      final bank = FakeBank();
      await open(tester, bank, way.location);
      await way.send(tester);
      await tester.pumpAndSettle();
      expect(find.text(way.done), findsOneWidget);
      expect(find.byType(Slip), findsOneWidget);
      expect(bank.sent, hasLength(1));
      expect(bank.available, start - way.cost);
    });

    testWidgets('$name with a lost answer is settled, never paid twice', (tester) async {
      final bank = FakeBank()..fault = .answerLost;
      final store = MemoryStore();
      await open(tester, bank, way.location, store);
      await way.send(tester);
      expect(find.text('Status not known yet'), findsOneWidget);
      expect(find.textContaining('Pay Rp'), findsNothing);
      expect(find.text('Try again'), findsNothing);

      // Also when the app is closed in the meantime.
      bank.offline = true;
      await open(tester, bank, '/home', store);
      expect(find.text('Status not known yet'), findsOneWidget);
      bank.offline = false;
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text(way.done), findsOneWidget);
      expect(bank.sent, hasLength(1));
      expect(bank.available, start - way.cost);
    });

    testWidgets('$name that never arrived is proven so', (tester) async {
      final bank = FakeBank()..fault = .late;
      await open(tester, bank, way.location);
      await way.send(tester);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.textContaining('No money left your account'), findsOneWidget);
      expect(bank.deliverLate(), {'code': 'not_sent'});
      expect(bank.available, start);
    });
  }

  testWidgets('while one payment has no answer, no other can start', (tester) async {
    final bank = FakeBank()..fault = .answerLost;
    final store = MemoryStore();
    await open(tester, bank, '/bills', store);
    await ways['a bill']!.send(tester);
    bank.offline = true;
    for (final location in [
      '/transfer',
      '/goals/1',
      '/deposits/1',
      '/deposits/new',
      '/card/purchase',
      '/schedules/new',
    ]) {
      await open(tester, bank, location, store);
      expect(find.text('Status not known yet'), findsOneWidget, reason: location);
      expect(find.byType(FilledButton), findsNothing, reason: location);
    }
  });

  testWidgets('a wrong PIN keeps the bill open and the key', (tester) async {
    final bank = FakeBank();
    await open(tester, bank, '/bills');
    await tap(tester, find.text('Listrik Contoh'));
    await tap(tester, find.text('Pay Rp201.500'));
    await enterPin(tester, '111111');
    await tester.pumpAndSettle();
    expect(find.text('Wrong PIN. 2 attempts left.'), findsOneWidget);
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(find.text('Payment complete'), findsOneWidget);
    expect(bank.sent, hasLength(1));
  });

  testWidgets('a refused purchase says why, and that no money left', (tester) async {
    final bank = FakeBank();
    await open(tester, bank, '/card/purchase');
    await tap(tester, find.text('Elektronik Contoh'));
    await tap(tester, find.text('Pay Rp7.250.000'));
    expect(find.textContaining('Above the limit per purchase, Rp5.000.000'), findsOneWidget);
    expect(find.textContaining('No money has left your account'), findsOneWidget);
    expect(bank.available, start);
  });

  testWidgets('a code is read, typed or scanned, and anything else is refused', (tester) async {
    await open(tester, FakeBank(), '/scan');
    await tester.enterText(find.byType(TextField), '00020101021126570011');
    await tester.pump();
    await tap(tester, find.text('Check'));
    expect(find.textContaining('This is not a Bank Imbang code'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'IMBANG:1058568088');
    await tester.pump();
    await tap(tester, find.text('Check'));
    // The recipient is known, the amount is still theirs to choose.
    expect(find.text('Sari Wijaya'), findsOneWidget);
    expect(find.text('How much?'), findsOneWidget);
  });

  testWidgets('the own code can carry an amount', (tester) async {
    await open(tester, FakeBank(), '/qr');
    expect(find.byType(QrCodeView), findsOneWidget);
    expect(find.text('IMBANG:1084880218'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '45000');
    await tester.pump();
    await tap(tester, find.text('Make code'));
    expect(find.text('IMBANG:1084880218:45000'), findsOneWidget);
  });

  testWidgets('a schedule shows its dates first, and is made once', (tester) async {
    final bank = FakeBank()..fault = .answerLost;
    await open(tester, bank, '/schedules/new');
    await tap(tester, find.text('Sari Wijaya'));
    await tester.enterText(find.byType(TextField).first, '25000000');
    await tester.pump();
    await tap(tester, find.text('Continue'));
    expect(find.textContaining('must be below Rp25.000.000'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '350000');
    await tester.pump();
    await tap(tester, find.text('Continue'));
    expect(find.text('Every month'), findsOneWidget);
    expect(find.text('Feb 28, 2026\nMar 31, 2026'), findsOneWidget);
    await tap(tester, find.text('Schedule Rp350.000'));
    await enterPin(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Scheduled transfer created'), findsOneWidget);
    expect(bank.sent.single, containsPair('p_repeat', 'monthly'));
    expect(bank.sent.single, containsPair('p_date', '2026-01-15'));
    expect(bank.available, start);
  });

  testWidgets('a schedule is cancelled only after asking', (tester) async {
    final bank = FakeBank();
    await open(tester, bank, '/schedules');
    await tap(tester, find.byTooltip('Cancel the schedule to Sari Wijaya'));
    await tap(tester, find.text('Keep it'));
    expect(bank.calls, isNot(contains('cancel_schedule')));
    await tap(tester, find.byTooltip('Cancel the schedule to Sari Wijaya'));
    await tap(tester, find.text('Cancel schedule'));
    expect(find.text('Nothing scheduled'), findsOneWidget);
  });

  testWidgets('closing a goal returns everything', (tester) async {
    final bank = FakeBank();
    await open(tester, bank, '/goals/1');
    await tap(tester, find.widgetWithText(OutlinedButton, 'Close goal'));
    await tap(tester, find.widgetWithText(FilledButton, 'Close goal'));
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(find.text('Goal closed'), findsOneWidget);
    expect(bank.sent.single, containsPair('p_amount', null));
    expect(bank.available, start + 1250000);
  });

  testWidgets('a goal is created, and trying again keeps its key', (tester) async {
    final bank = FakeBank()..hasGoal = false;
    await open(tester, bank, '/goals');
    await tap(tester, find.widgetWithText(FilledButton, 'New goal'));
    await tester.enterText(find.byType(TextField).first, 'Laptop');
    await tester.enterText(find.byType(TextField).last, '9000000');
    await tester.pump();
    await tap(tester, find.widgetWithText(FilledButton, 'New goal'));
    expect(find.text('Rp1.250.000'), findsOneWidget);
  });

  testWidgets('the card blocks at once, and opens with the PIN', (tester) async {
    final bank = FakeBank();
    await open(tester, bank, '/card');
    expect(find.text('0000 0014 8191 5356'), findsOneWidget);
    await tap(tester, find.text('Block card'));
    expect(find.text('Blocked'), findsOneWidget);
    expect(find.text('Try a purchase'), findsNothing);
    await tap(tester, find.text('Unblock card'));
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(find.text('The card works again'), findsOneWidget);
    await tap(tester, find.text('Done'));
    expect(find.text('Try a purchase'), findsOneWidget);
  });

  testWidgets('a card that the bank blocked has no way to open it here', (tester) async {
    final bank = FakeBank();
    bank.card = {...bank.card!, 'status': 'blocked', 'blockedBy': 'staff'};
    await open(tester, bank, '/card');
    expect(find.textContaining('Only they can unblock it'), findsOneWidget);
    expect(find.text('Unblock card'), findsNothing);
  });

  testWidgets('limits that are too high come back with the maximum', (tester) async {
    final bank = FakeBank();
    await open(tester, bank, '/card/limits');
    await tester.enterText(find.byType(TextField).first, '11000000');
    await tester.pump();
    await tap(tester, find.text('Continue'));
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('At most Rp10.000.000 per purchase'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '9000000');
    await tester.pump();
    await tap(tester, find.text('Continue'));
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(find.text('Card limits changed'), findsOneWidget);
    expect(bank.card, containsPair('limitEach', 9000000));
  });

  testWidgets('the daily limit is set and turned off again', (tester) async {
    final bank = FakeBank();
    await open(tester, bank, '/daily-limit');
    expect(find.text('Not set'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '2000000');
    await tester.pump();
    await tap(tester, find.text('Set limit'));
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(bank.dailyLimit, 2000000);
    await open(tester, bank, '/daily-limit');
    await tap(tester, find.text('Turn the limit off'));
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(bank.dailyLimit, isNull);
  });

  testWidgets('a field is named by its label, not by the text around it', (tester) async {
    final semantics = tester.ensureSemantics();
    for (final (location, label) in [
      ('/daily-limit', 'New limit per day'),
      ('/scan', 'Or type the code'),
      ('/qr', 'Amount (optional)'),
    ]) {
      await open(tester, FakeBank(), location);
      expect(tester.getSemantics(find.byType(TextField)).label, label, reason: location);
    }
    semantics.dispose();
  });

  testWidgets('interest shows its tax, who paid it, and the date of the bank', (tester) async {
    await open(tester, FakeBank(), '/slip/j9');
    expect(find.text('Bank Imbang'), findsAtLeast(2));
    expect(find.text('Rp206.712'), findsOneWidget);
    expect(find.text('-Rp41.342'), findsOneWidget);
    expect(find.text('Rp165.370'), findsOneWidget);
    // The bank closed 31 January while the clock said 15 January.
    expect(find.text('Jan 31, 2026'), findsOneWidget);
    expect(find.text('Fee'), findsNothing);
    await open(tester, FakeBank(), '/slip/t1');
    expect(find.text("Bank's date"), findsNothing);
  });

  testWidgets('while the bank closes its day, a refused payment says no money left', (
    tester,
  ) async {
    await open(tester, FakeBank()..refusal = {'code': 'day_closing'}, '/bills');
    await ways['a bill']!.send(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('No money has left your account.'), findsOneWidget);
  });

  testWidgets('before a deposit opens, everything it will do is on screen', (tester) async {
    final bank = FakeBank();
    await open(tester, bank, '/deposits/new');
    await tester.enterText(find.byType(TextField), '5000000');
    await tester.pump();
    await tap(tester, find.text('Continue'));
    expect(find.textContaining('Rp8.000.000'), findsWidgets);
    expect(find.text('Check before you continue'), findsNothing);
    await tester.enterText(find.byType(TextField), '10000000');
    await tester.pump();
    await tap(tester, find.textContaining('3 months'));
    await tap(tester, find.text('Renew together with the interest'));
    await tap(tester, find.text('Continue'));
    for (final text in [
      '3 months',
      '3.25% a year',
      'Apr 15, 2026',
      '+Rp80.136',
      '-Rp16.027',
      'Rp10.064.109',
      'Renew together with the interest',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.textContaining('pay a penalty of Rp50.000'), findsOneWidget);
    await tap(tester, find.text('Open deposit of Rp10.000.000'));
    await enterPin(tester);
    await tester.pumpAndSettle();
    expect(bank.sent.single, containsPair('p_at_maturity', 'renew_all'));
    expect(bank.sent.single, containsPair('p_months', 3));
  });

  testWidgets('leaving early shows the penalty, and a matured deposit has none', (tester) async {
    await open(tester, FakeBank(), '/deposits/1');
    await tap(tester, find.text('Withdraw early'));
    expect(find.text('Not matured yet'), findsOneWidget);
    expect(find.text('-Rp50.000'), findsOneWidget);
    await tap(tester, find.text('Withdraw Rp9.950.000'));
    await enterPin(tester);
    await tester.pumpAndSettle();
    // On the receipt it is a penalty, not a fee.
    expect(find.text('Penalty'), findsOneWidget);
    expect(find.text('Fee'), findsNothing);

    await open(tester, FakeBank()..depositMatured = true, '/deposits/1');
    await tap(tester, find.text('Withdraw'));
    expect(find.text('Not matured yet'), findsNothing);
    expect(find.text('+Rp81.918'), findsOneWidget);
    expect(find.text('Withdraw Rp10.065.535'), findsOneWidget);
  });

  testWidgets('when the amount changed meanwhile, nothing is withdrawn', (tester) async {
    final bank = FakeBank()..depositChanged = true;
    await open(tester, bank, '/deposits/1');
    await ways['leaving a deposit']!.send(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('The amount has changed.'), findsOneWidget);
    expect(bank.available, start);
  });

  testWidgets('what happens at maturity can be changed until then', (tester) async {
    final bank = FakeBank();
    await open(tester, bank, '/deposits/1');
    await tap(tester, find.text('Renew, interest to my account'));
    expect(bank.depositEnd, 'renew_principal');
    bank.offline = true;
    await open(tester, bank, '/deposits/1');
    expect(bank.depositEnd, 'renew_principal');
  });

  /// From the amount to the review of the application.
  Future<void> applyForLoan(WidgetTester tester, {String? income}) async {
    await tester.enterText(find.byType(TextField), '12000000');
    await tester.pump();
    await tap(tester, find.text('Calculate installments'));
    await tap(tester, find.text('Continue to apply'));
    await tap(tester, find.text('Education'));
    if (income != null) await tap(tester, find.text(income).first);
    await tap(tester, find.text('Continue'));
  }

  testWidgets('a loan is calculated first, and a new amount needs a new calculation', (
    tester,
  ) async {
    final bank = FakeBank()..hasLoan = false;
    await open(tester, bank, '/loans/new');
    await tester.enterText(find.byType(TextField), '1000000');
    await tester.pump();
    await tap(tester, find.text('Calculate installments'));
    expect(find.textContaining('Rp5.000.000'), findsWidgets);
    expect(find.text('Continue to apply'), findsNothing);
    await tester.enterText(find.byType(TextField), '12000000');
    await tester.pump();
    await tap(tester, find.text('Calculate installments'));
    for (final text in ['Rp1.066.185', 'Rp1.066.187', 'Rp794.222', 'Rp12.794.222', '12% a year']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    await tap(tester, find.text('Show schedule'));
    expect(find.text('Installment 12'), findsOneWidget);
    await tap(tester, find.text('Hide schedule'));
    await tap(tester, find.text('24 months'));
    expect(find.text('Continue to apply'), findsNothing);
    expect(bank.sent, isEmpty);
  });

  testWidgets('an application moves no money, and is sent once when the answer is lost', (
    tester,
  ) async {
    final bank = FakeBank()
      ..hasLoan = false
      ..fault = .answerLost;
    await open(tester, bank, '/loans/new');
    await applyForLoan(tester);
    expect(find.text('8.9% of at most 35%'), findsOneWidget);
    expect(find.text('Installments too high'), findsNothing);
    await tap(tester, find.text('Apply for a loan of Rp12.000.000'));
    await enterPin(tester);
    expect(find.text('Status not known yet'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Application sent'), findsOneWidget);
    expect(find.textContaining('No money has arrived yet'), findsOneWidget);
    expect(bank.sent.single, containsPair('p_purpose', 'education'));
    expect(bank.available, start);

    // There it can be taken back, and no second one is possible until then.
    bank.fault = .none;
    await open(tester, bank, '/loans');
    expect(find.textContaining('Under review'), findsOneWidget);
    await tap(tester, find.text('Cancel application'));
    expect(find.textContaining('Under review'), findsNothing);
  });

  testWidgets('installments above the limit are said before applying', (tester) async {
    await open(tester, FakeBank()..hasLoan = false, '/loans/new');
    await applyForLoan(tester, income: 'Rp3.000.000');
    expect(find.text('Installments too high'), findsOneWidget);
    expect(find.text('35.6% of at most 35%'), findsOneWidget);
  });

  testWidgets('a late installment names its fee, and one that is too early waits', (tester) async {
    await open(tester, FakeBank()..daysLate = 5, '/loans/1');
    expect(find.text('5 days late'), findsOneWidget);
    await tap(tester, find.text('Pay installment of Rp1.116.185'));
    expect(find.text('Rp50.000'), findsOneWidget);
    await open(tester, FakeBank()..mayPayLoan = false, '/loans/1');
    expect(find.text('The next installment can be paid from Feb 15, 2026.'), findsOneWidget);
    await tester.tap(find.text('Pay installment of Rp1.066.185'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Check before you continue'), findsNothing);
  });

  testWidgets('when the amount owed changed meanwhile, nothing is paid', (tester) async {
    final bank = FakeBank()..loanChanged = true;
    await open(tester, bank, '/loans/1');
    await ways['paying off a loan']!.send(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('has changed'), findsOneWidget);
    expect(bank.available, start);
  });
}
