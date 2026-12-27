import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bank_data.dart';
import '../l10n/l10n.dart';
import '../money.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/states.dart';
import 'home_screen.dart';

class AccountScreen extends ConsumerWidget {
  const AccountScreen({required this.id, super.key});

  final int? id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    final home = ref.watch(homeProvider);
    final account = home.value?.accounts.where((a) => a.id == id).firstOrNull;
    return FlowPage(
      title: account == null ? t.accounts : productName(t, account.product),
      children: [
        AsyncBody(
          value: home,
          onRetry: () => ref.invalidate(homeProvider),
          builder: (_) => account == null
              ? StateMessage(kind: .error, title: t.loadFailedTitle, body: t.loadFailedBody)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [
                    if (account.status == 'frozen')
                      StateMessage(kind: .error, title: t.statusFrozen, body: t.frozenNotice),
                    Panel(
                      child: Column(
                        children: [
                          DetailRow(t.accountNumber, account.number),
                          DetailRow(t.ledgerBalance, formatRupiah(account.ledger)),
                          DetailRow(t.heldBalance, formatRupiah(account.held)),
                          DetailRow(t.minimumBalance, formatRupiah(account.minimum)),
                          const Divider(height: 16),
                          DetailRow(
                            t.availableBalance,
                            formatRupiah(account.available),
                            strong: true,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
