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
import '../widgets/movement.dart';
import '../widgets/states.dart';

/// What left the customer in one month, by kind. Every amount and share comes
/// from the server, and every one opens into the transactions behind it.
class SpendingScreen extends ConsumerStatefulWidget {
  const SpendingScreen({super.key});

  @override
  ConsumerState<SpendingScreen> createState() => _SpendingScreenState();
}

class _SpendingScreenState extends ConsumerState<SpendingScreen> {
  /// Null: the month that the bank is in.
  String? _month;
  String? _open;

  void _go(String month) => setState(() {
    _month = month;
    _open = null;
  });

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final provider = spendingProvider(_month);
    return FlowPage(
      title: t.spending,
      children: [
        AsyncBody(
          value: ref.watch(provider),
          onRetry: () => ref.invalidate(provider),
          rows: 5,
          builder: (spending) => _body(context, spending),
        ),
      ],
    );
  }

  Widget _body(BuildContext context, Json spending) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    final muted = context.text.bodyMedium!.copyWith(color: context.colors.mutedText);
    final month = spending['month'] as String;
    // Newest first.
    final months = (spending['months'] as List).cast<String>();
    final at = months.indexOf(month);
    final groups = (spending['groups'] as List).cast<Json>();
    IconButton step(int to, IconData icon, String label) => IconButton(
      tooltip: label,
      onPressed: online && to >= 0 && to < months.length ? () => _go(months[to]) : null,
      icon: Icon(icon),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        Row(
          children: [
            step(at + 1, Icons.chevron_left, t.monthEarlier),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  formatMonth(context, month),
                  textAlign: TextAlign.center,
                  style: context.text.titleMedium,
                ),
              ),
            ),
            step(at - 1, Icons.chevron_right, t.monthLater),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t.spendingTotal, style: muted),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatRupiah(spending['total'] as int),
                style: context.text.displayLarge!.money,
              ),
            ),
            if (spending['running'] as bool) Text(t.spendingRunning, style: muted),
            if (spending['before'] case final int before)
              Text(t.spendingBefore(formatRupiah(before)), style: muted.money),
          ],
        ),
        if (groups.isEmpty)
          StateMessage(kind: .empty, title: t.spendingNone, body: t.spendingNoneBody)
        else
          RowList([
            for (final group in groups)
              _Group(
                group,
                open: _open == group['kind'],
                onTap: () =>
                    setState(() => _open = _open == group['kind'] ? null : group['kind'] as String),
              ),
          ]),
        Text(t.spendingNote, style: muted),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.group, {required this.open, required this.onTap});

  final Json group;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final c = context.colors;
    final muted = context.text.bodySmall!.copyWith(color: c.mutedText);
    final percent = group['percent'] as int;
    final count = group['count'] as int;
    final items = [for (final item in group['items'] as List) ActivityItem.fromJson(item as Json)];
    final (name, icon) = switch (group['kind']) {
      'bills' => (t.bills, Icons.receipt_long_outlined),
      'card' => (t.spendCard, Icons.credit_card),
      'cash' => (t.kindWithdrawal, Icons.payments_outlined),
      'loans' => (t.kindLoanPayment, Icons.request_quote_outlined),
      'fees' => (t.spendFees, Icons.percent),
      _ => (t.spendTransfers, Icons.arrow_forward),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    Row(
                      spacing: 12,
                      children: [
                        Icon(icon, color: c.primary),
                        Expanded(
                          child: AmountRow(
                            amount: Text(
                              formatRupiah(group['amount'] as int),
                              style: context.text.titleMedium!.money,
                            ),
                            trailing: Icon(
                              open ? Icons.expand_less : Icons.expand_more,
                              color: c.mutedText,
                            ),
                            children: [
                              Text(name, style: context.text.bodyLarge),
                              Text(
                                '${percent == 0 ? '<1' : percent}%  ${t.spendingCount(count)}',
                                style: muted.money,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    ShareBar(percent),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (open) ...[
          const Divider(),
          for (final item in items)
            Movement.item(
              context,
              item,
              withDate: true,
              onTap: () => context.push('/slip/${item.slip}'),
            ),
          if (count > items.length)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Text(t.spendingNewest(items.length), style: muted),
            ),
        ],
      ],
    );
  }
}
