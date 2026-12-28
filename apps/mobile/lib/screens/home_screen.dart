import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../money.dart';
import '../settings.dart';
import '../theme/theme.dart';
import '../widgets/async_body.dart';
import '../widgets/balance.dart';
import '../widgets/layout.dart';
import '../widgets/movement.dart';
import '../widgets/screen.dart';
import '../widgets/states.dart';
import '../widgets/status_label.dart';
import '../widgets/transfer_notice.dart';
import 'deposits_screen.dart';
import 'loans_screen.dart';
import 'goals_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    final home = ref.watch(homeProvider);
    final hidden = ref.watch(hideBalanceProvider);
    final online = ref.watch(onlineProvider);
    return RefreshIndicator(
      onRefresh: () => ref.refresh(homeProvider.future).then((_) {}, onError: (_) {}),
      child: ScreenBody(
        title: switch (home.value) {
          final home? => t.greeting(home.name),
          null => t.navHome,
        },
        children: [
          const TransferNotice(),
          AsyncBody(
            value: home,
            onRetry: () => ref.invalidate(homeProvider),
            rows: 5,
            builder: (home) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 28,
              children: [
                Columns(gap: 28, [
                  Balance(
                    amount: home.available,
                    hidden: hidden,
                    onToggle: ref.read(hideBalanceProvider.notifier).toggle,
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      FilledButton.icon(
                        // Without a connection no money action can start.
                        onPressed: online ? () => context.push('/transfer') : null,
                        icon: const Icon(Icons.arrow_forward),
                        label: Text(t.transfer),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final (label, icon, path) in [
                            (t.bills, Icons.receipt_long_outlined, '/bills'),
                            (t.schedules, Icons.event_repeat_outlined, '/schedules'),
                            (t.goals, Icons.savings_outlined, '/goals'),
                            (t.deposits, Icons.lock_clock_outlined, '/deposits'),
                            (t.loans, Icons.request_quote_outlined, '/loans'),
                          ])
                            OutlinedButton.icon(
                              onPressed: () => context.push(path),
                              icon: Icon(icon),
                              label: Text(label),
                            ),
                        ],
                      ),
                    ],
                  ),
                ]),
                Columns(gap: 28, [
                  Section(
                    title: t.accounts,
                    child: Panel(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          for (final (i, account) in home.accounts.indexed) ...[
                            if (i > 0) const Divider(),
                            _AccountRow(account, hidden: hidden),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (home.goals.isNotEmpty)
                    Section(
                      title: t.goals,
                      child: GoalList(home.goals, hidden: hidden),
                    ),
                  if (home.deposits.isNotEmpty)
                    Section(
                      title: t.deposits,
                      child: DepositList(home.deposits, hidden: hidden),
                    ),
                  if (home.loans.isNotEmpty)
                    Section(
                      title: t.loans,
                      child: LoanList(home.loans, hidden: hidden),
                    ),
                  if (home.upcoming.isNotEmpty)
                    Section(
                      title: t.upcoming,
                      child: RowList([
                        for (final item in home.upcoming)
                          TapRow(
                            title: item['name'] as String? ?? t.kindLoanPayment,
                            amount: formatRupiah(item['amount'] as int),
                            details: [formatDate(context, item['date'] as String)],
                            onTap: () => context.push(switch (item['kind']) {
                              'bill' => '/bills',
                              'loan' => '/loans/${item['id']}',
                              _ => '/schedules',
                            }),
                          ),
                      ]),
                    ),
                  Section(
                    title: t.recentActivity,
                    action: TextButton(
                      onPressed: () => context.go('/activity'),
                      child: Text(t.seeAll),
                    ),
                    child: home.recent.isEmpty
                        ? StateMessage(kind: .empty, title: t.emptyTitle, body: t.emptyBody)
                        : MovementList(home.recent, withDate: true),
                  ),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String productName(L10n t, String product) => switch (product) {
  'current' => t.productCurrent,
  _ => t.productSavings,
};

class _AccountRow extends StatelessWidget {
  const _AccountRow(this.account, {required this.hidden});

  final Account account;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final muted = context.text.bodySmall!.copyWith(color: context.colors.mutedText);
    return MergeSemantics(
      child: InkWell(
        onTap: () => context.push('/account/${account.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: AmountRow(
            amount: Text(
              hidden ? 'Rp••••••' : formatRupiah(account.available),
              semanticsLabel: hidden ? t.balanceHidden : null,
              style: context.text.titleMedium!.money,
            ),
            trailing: Icon(Icons.chevron_right, color: context.colors.mutedText),
            children: [
              Text(productName(t, account.product), style: context.text.titleMedium),
              Text(account.number, style: muted.money),
              if (account.status == 'frozen')
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: StatusLabel(TransferStatus.frozen),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Transactions on one surface. Each opens its slip.
class MovementList extends StatelessWidget {
  const MovementList(this.items, {this.withDate = false, super.key});

  final List<ActivityItem> items;

  /// For lists that are not grouped by day.
  final bool withDate;

  @override
  Widget build(BuildContext context) => Panel(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        for (final (i, item) in items.indexed) ...[
          if (i > 0) const Divider(),
          Movement.item(
            context,
            item,
            withDate: withDate,
            onTap: () => context.push('/slip/${item.slip}'),
          ),
        ],
      ],
    ),
  );
}
