import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'dates.dart';
import 'l10n/l10n.dart';
import 'money.dart';
import 'transfer.dart';

/// The server answers with codes. This turns one into a sentence.
String replyMessage(BuildContext context, Json reply) {
  final t = L10n.of(context);
  String time(String key) => formatTime(context, DateTime.parse(reply[key] as String));
  return switch (reply['code']) {
    'offline' => t.needConnection,
    'code_not_found' => t.codeNotFound,
    'code_used_up' => t.codeUsedUp,
    'too_many_attempts' => t.tooManyAttempts(time('retryAt')),
    'full' => t.demoFull(time('freeAt')),
    'no_template' => t.demoNotReady,
    'wrong_pin' => t.wrongPin(reply['attemptsLeft'] as int),
    'pin_locked' => t.pinLocked(time('until')),
    'quick_unlock_off' => t.errQuickUnlockOff,
    'invalid_number' => t.errInvalidNumber,
    'recipient_not_found' => t.errRecipientNotFound,
    'recipient_not_active' => t.errRecipientNotActive,
    'same_account' => t.errSameAccount,
    'daily_limit' => t.errDailyLimit(formatRupiah(reply['remaining'] as int)),
    'insufficient_funds' => t.errInsufficientFunds,
    'account_not_active' => t.errAccountNotActive,
    'invalid_amount' => t.errInvalidAmount,
    'amount_too_small' => t.errAmountTooSmall(formatRupiah(reply['minimum'] as int)),
    'amount_too_large' => t.errAmountTooLarge(formatRupiah(reply['maximum'] as int)),
    'day_closing' => t.errDayClosing,
    'outside_hours' => t.errOutsideHours(reply['opensAt'] as String, reply['closesAt'] as String),
    'too_many_customers' => t.errTooManyCustomers,
    'own_limit' => t.errOwnLimit(formatRupiah(reply['remaining'] as int)),
    'bill_paid' => t.errBillPaid,
    'card_blocked' => t.errCardBlocked,
    'blocked_by_bank' => t.cardBlockedByBank,
    'card_limit_each' => t.errCardLimitEach(formatRupiah(reply['maximum'] as int)),
    'card_limit_daily' => t.errCardLimitDaily(formatRupiah(reply['remaining'] as int)),
    'invalid_limit' => t.errInvalidLimit,
    'limit_too_high' => t.errLimitTooHigh(
      formatRupiah(reply['maxEach'] as int),
      formatRupiah(reply['maxDaily'] as int),
    ),
    'invalid_qr' => t.errInvalidQr,
    'name_required' => t.errNameRequired,
    'too_many_goals' => t.errTooManyGoals,
    'goal_not_found' => t.errGoalNotFound,
    'too_many_deposits' => t.errTooManyDeposits,
    'deposit_not_found' => t.errDepositNotFound,
    'amount_changed' => t.errAmountChanged,
    'statement_not_ready' => t.errStatementNotReady,
    'loan_overdue' => t.errLoanOverdue,
    'too_many_loans' => t.errTooManyLoans,
    'already_applied' => t.errAlreadyApplied,
    'loan_ended' => t.errLoanEnded,
    'loan_not_found' || 'application_not_found' => t.errLoanNotFound,
    'too_early' => t.errTooEarly,
    'already_decided' => t.errAlreadyDecided,
    'too_large_to_schedule' => t.errTooLargeToSchedule(formatRupiah(reply['below'] as int)),
    'invalid_date' => t.errInvalidDate,
    'too_many_schedules' => t.errTooManySchedules,
    _ => t.requestFailed,
  };
}

/// The words for one request: what it is inside a sentence, and how it ended.
({String what, String done, String failed, String notSent}) requestWords(
  L10n t,
  MoneyRequest request,
) {
  final amount = formatRupiah(request.amount);
  final name = request.name;
  final (what, done) = switch (request.action) {
    .transfer => (t.whatTransfer(amount, name), t.doneTitle),
    .schedule => (t.whatSchedule(amount, name), t.doneSchedule),
    .bill => (t.whatBill(amount, name), t.doneBill),
    .topUp => (t.whatTopUp(amount, name), t.doneBill),
    .purchase => (t.whatPurchase(amount, name), t.donePurchase),
    .goalIn => (t.whatGoalIn(amount, name), t.doneGoalIn),
    .goalOut => (t.whatGoalOut(amount, name), t.doneGoalOut),
    .goalClose => (t.whatGoalOut(amount, name), t.doneGoalClose),
    .depositOpen => (t.whatDepositOpen(amount), t.doneDepositOpen),
    .depositOut => (t.whatDepositOut(amount), t.doneDepositOut),
    .loanApply => (t.whatLoanApply(amount), t.doneLoanApply),
    .loanPay => (t.whatLoanPay(amount), t.doneLoanPay),
    .loanPayoff => (t.whatLoanPayoff(amount), t.doneLoanPayoff),
  };
  final transfer = request.action == .transfer;
  return (
    what: what,
    done: done,
    failed: transfer ? t.errorTitle : t.failedOther,
    notSent: transfer ? t.notSentTitle : t.notSentOther,
  );
}

/// How a transfer to another bank travels.
String methodName(L10n t, String kind) => switch (kind) {
  'clearing' => t.kindClearing,
  'high_value' => t.kindHighValue,
  _ => t.kindInstant,
};

/// What became of a transfer, from its slip: a title, and where the money is.
({String title, String? body}) transferOutcome(BuildContext context, Json slip) {
  final t = L10n.of(context);
  final bank = (slip['to'] as Json?)?['bank'] as String? ?? t.appName;
  return switch (slip['status']) {
    'held' => (
      title: t.heldTitle,
      body: switch (slip['expiresAt']) {
        final String until => t.heldBody(formatDateTime(context, DateTime.parse(until))),
        _ => null,
      },
    ),
    'processing' => (
      title: t.processingTitle,
      body: slip['clearing'] == 'waiting' ? t.processingBatch(bank) : t.processingSent(bank),
    ),
    // Sent back by the other bank, or reversed by this one.
    'returned' when slip['clearing'] == 'rejected' => (
      title: t.refusedTitle,
      body: t.refusedBody(formatRupiah(slip['total'] as int)),
    ),
    'returned' => (title: t.returnedTitle, body: t.moneyBack),
    'rejected' => (title: t.rejectedTitle, body: t.moneyBack),
    'expired' => (title: t.expiredTitle, body: t.moneyBack),
    _ => (
      title: switch (slip['transferKind'] ?? slip['kind']) {
        'bill' => t.doneBill,
        'card' => t.donePurchase,
        'goal_in' => t.doneGoalIn,
        'goal_out' => t.doneGoalOut,
        'deposit_in' => t.doneDepositOpen,
        'deposit_out' => t.doneDepositOut,
        'loan_payout' => t.kindLoanPayout,
        'loan_payment' when (slip['loan'] as Json?)?['kind'] == 'payoff' => t.doneLoanPayoff,
        'loan_payment' => t.doneLoanPay,
        'interest' => t.kindInterest,
        'account_fee' => t.kindAccountFee,
        _ => t.doneTitle,
      },
      body: null,
    ),
  };
}
