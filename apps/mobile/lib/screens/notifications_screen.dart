import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../money.dart';
import '../theme/theme.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/states.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    return FlowPage(
      title: t.notifications,
      children: [
        AsyncBody(
          value: ref.watch(notificationsProvider),
          onRetry: () => ref.invalidate(notificationsProvider),
          rows: 5,
          builder: (items) => items.isEmpty
              ? StateMessage(kind: .empty, title: t.notifEmptyTitle, body: t.notifEmptyBody)
              : Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, item) in items.indexed) ...[
                        if (i > 0) const Divider(),
                        _Notification(item),
                      ],
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _Notification extends StatelessWidget {
  const _Notification(this.item);

  final Json item;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final data = item['data'] as Json;
    // Only what is about money has these two.
    final name = data['name'] as String? ?? '';
    final amount = formatRupiah(data['amount'] as int? ?? 0);
    final slip = item['slip'];
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      tileColor: item['unread'] as bool ? context.colors.primarySubtle : null,
      title: Text(switch (item['kind']) {
        'transfer_received' => t.notifReceived(name, amount),
        'transfer_approved' => t.notifApproved(amount, name),
        'transfer_rejected' => t.notifRejected(amount, name),
        'transfer_delivered' => t.notifDelivered(name, amount),
        'transfer_refused' => t.notifRefused(name, amount),
        'transfer_returned' when data['direction'] == 'in' => t.notifReturnedIn(amount, name),
        'transfer_returned' => t.notifReturnedOut(amount, name),
        'schedule_paid' => t.notifSchedulePaid(amount, name),
        'schedule_failed' => t.notifScheduleFailed(amount, name, _reason(t, data['reason'])),
        'card_blocked' => t.notifCardBlocked,
        'card_unblocked' => t.notifCardUnblocked,
        'deposit_matured' => t.notifDepositMatured(amount, data['account'] as String),
        'deposit_renewed' => t.notifDepositRenewed(
          amount,
          formatDate(context, data['date'] as String),
          formatRupiah(data['interest'] as int),
        ),
        'loan_approved' => t.notifLoanApproved(amount, data['account'] as String),
        'loan_rejected' => t.notifLoanRejected(amount),
        'loan_due' => t.notifLoanDue(amount, formatDate(context, data['date'] as String)),
        'loan_paid' => t.notifLoanPaid(data['number'] as int, data['months'] as int, amount),
        'loan_missed' => t.notifLoanMissed(amount),
        'loan_late_fee' => t.notifLoanLateFee(amount),
        'loan_finished' => t.notifLoanFinished(amount),
        'interest_paid' => t.notifInterest(amount, data['account'] as String),
        _ => t.notifExpired(amount, name),
      }, style: context.text.bodyLarge),
      subtitle: Text(
        formatDateTime(context, DateTime.parse(item['at'] as String)),
        style: context.text.bodySmall!.copyWith(color: context.colors.mutedText),
      ),
      onTap: () => switch (item['kind']) {
        'card_blocked' || 'card_unblocked' => context.go('/card'),
        'interest_paid' || 'deposit_matured' => context.go('/activity'),
        'deposit_renewed' => context.push('/deposits'),
        final String kind when kind.startsWith('loan_') => context.push('/loans'),
        _ when slip != null => context.push('/slip/$slip'),
        _ => context.push('/schedules'),
      },
    );
  }

  static String _reason(L10n t, Object? code) => switch (code) {
    'insufficient_funds' => t.errInsufficientFunds,
    'account_not_active' => t.errAccountNotActive,
    'recipient_not_active' => t.errRecipientNotActive,
    'daily_limit' || 'own_limit' => t.scheduleLimitReached,
    _ => t.errorBody,
  };
}
