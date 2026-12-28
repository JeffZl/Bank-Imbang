import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'dates.dart';
import 'l10n/l10n.dart';
import 'money.dart';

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
    'invalid_number' => t.errInvalidNumber,
    'recipient_not_found' => t.errRecipientNotFound,
    'recipient_not_active' => t.errRecipientNotActive,
    'same_account' => t.errSameAccount,
    'daily_limit' => t.errDailyLimit(formatRupiah(reply['remaining'] as int)),
    'insufficient_funds' => t.errInsufficientFunds,
    'account_not_active' => t.errAccountNotActive,
    'invalid_amount' => t.errInvalidAmount,
    'too_many_customers' => t.errTooManyCustomers,
    _ => t.requestFailed,
  };
}
