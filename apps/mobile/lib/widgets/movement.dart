import 'package:material_ui/material_ui.dart';

import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../money.dart';
import '../theme/theme.dart';
import 'layout.dart';
import 'status_label.dart';

/// Money in and out differ by sign and label, never by color alone.
class Movement extends StatelessWidget {
  const Movement({
    required this.title,
    required this.amount,
    required this.incoming,
    this.detail,
    this.status = TransferStatus.completed,
    this.onTap,
    super.key,
  });

  Movement.item(
    BuildContext context,
    ActivityItem item, {
    bool withDate = false,
    this.onTap,
    super.key,
  }) : title = _title(L10n.of(context), item),
       amount = item.amount,
       incoming = item.incoming,
       status = item.status,
       detail = [
         withDate ? formatShort(context, item.day, item.at) : formatTime(context, item.at),
         if (item.note.isNotEmpty) item.note,
       ].join('  ');

  final String title;
  final int amount;
  final bool incoming;
  final String? detail;
  final TransferStatus status;
  final VoidCallback? onTap;

  static String _title(L10n t, ActivityItem item) => switch (item.kind) {
    'cash_deposit' => t.kindDeposit,
    'cash_withdrawal' => t.kindWithdrawal,
    'reversal' => t.kindReversal,
    'account_close' => t.kindClosing,
    'interest' => t.kindInterest,
    'interest_tax' => t.kindInterestTax,
    'account_fee' => t.kindAccountFee,
    'transfer_return' => t.kindReturn(item.party ?? ''),
    'bill_payment' => t.kindBill(item.party ?? ''),
    'card_purchase' => t.kindPurchase(item.party ?? ''),
    'goal_in' => t.kindGoalIn(item.party ?? ''),
    'goal_out' => t.kindGoalOut(item.party ?? ''),
    _ => item.incoming ? t.transferFrom(item.party ?? '') : t.transferTo(item.party ?? ''),
  };

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final c = context.colors;
    final muted = context.text.bodySmall!.copyWith(color: c.mutedText);
    // A request that ended without moving money has no sign.
    final moved = status != .rejected && status != .expired;
    return MergeSemantics(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 12, horizontal: onTap == null ? 0 : 16),
          child: AmountRow(
            crossAxisAlignment: CrossAxisAlignment.start,
            amount: Text(
              '${moved ? (incoming ? '+' : '-') : ''}${formatRupiah(amount)}',
              style: context.text.titleMedium!.money.copyWith(
                color: moved ? (incoming ? c.success : c.text) : c.mutedText,
              ),
            ),
            children: [
              Text(title, style: context.text.bodyLarge),
              Text(incoming ? t.moneyIn : t.moneyOut, style: muted),
              if (detail case final detail?) Text(detail, style: muted),
              if (status != .completed)
                Padding(padding: const EdgeInsets.only(top: 6), child: StatusLabel(status)),
            ],
          ),
        ),
      ),
    );
  }
}
