import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../money.dart';
import '../theme/theme.dart';
import '../transfer.dart';
import '../widgets/amount_field.dart';
import '../widgets/async_body.dart';
import '../widgets/layout.dart';
import '../widgets/money_flow.dart';

/// Bills and phone credit from fictional companies. The customer's numbers are
/// made up by the bank, so there is no field for a real one.
class BillsScreen extends ConsumerStatefulWidget {
  const BillsScreen({super.key});

  @override
  ConsumerState<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends ConsumerState<BillsScreen> {
  int? _from;

  MoneyDraft _draft({
    required String company,
    required String number,
    required int amount,
    required int fee,
    required int total,
    required Account from,
    required MoneyRequest Function(String key) request,
  }) {
    final t = L10n.of(context);
    return MoneyDraft(
      heading: t.payReview,
      rows: [
        DetailRow(t.company, company, strong: true),
        DetailRow(t.billNumber, number),
        DetailRow(t.slipFrom, from.number),
        const Divider(height: 16),
        DetailRow(t.amountLabel, formatRupiah(amount)),
        DetailRow(t.slipFee, fee == 0 ? t.free : formatRupiah(fee)),
        DetailRow(t.slipTotal, formatRupiah(total), strong: true),
        DetailRow(t.arrival, t.arrivalNow),
      ],
      button: t.payAmount(formatRupiah(total)),
      prompt: t.pinPromptPay(formatRupiah(total), company),
      request: request,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return MoneyFlow(
      title: t.bills,
      // Back to the list, where the next one may wait.
      onDone: () {},
      builder: (review) => AsyncBody(
        value: ref.watch(billsProvider),
        onRetry: () => ref.invalidate(billsProvider),
        rows: 5,
        builder: (data) => _list(t, data, review),
      ),
    );
  }

  Widget _list(L10n t, Json data, void Function(MoneyDraft) review) {
    final online = ref.watch(onlineProvider);
    final accounts = accountsOf(data);
    final from = accounts.where((a) => a.id == _from).firstOrNull ?? accounts.firstOrNull;
    final unpaid = (data['unpaid'] as List).cast<Json>();
    final paid = (data['paid'] as List).cast<Json>();
    String kind(Json bill) => bill['kind'] == 'electricity' ? t.billElectricity : t.billAccount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 28,
      children: [
        if (accounts.length > 1)
          AccountChoices(
            accounts: accounts,
            value: from?.id,
            onChanged: (id) => setState(() => _from = id),
          ),
        Section(
          title: t.billsUnpaid,
          child: unpaid.isEmpty
              ? Text(t.billsNone, style: context.text.bodyMedium)
              : RowList([
                  for (final bill in unpaid)
                    TapRow(
                      title: bill['company'] as String,
                      amount: formatRupiah(bill['total'] as int),
                      details: [
                        '${kind(bill)}  ${bill['number']}',
                        t.billDue(formatDate(context, bill['dueDate'] as String)),
                      ],
                      onTap: !online || from == null
                          ? null
                          : () => review(
                              _draft(
                                company: bill['company'] as String,
                                number: bill['number'] as String,
                                amount: bill['amount'] as int,
                                fee: bill['fee'] as int,
                                total: bill['total'] as int,
                                from: from,
                                request: (key) => MoneyRequest(
                                  key: key,
                                  action: .bill,
                                  amount: bill['total'] as int,
                                  name: bill['company'] as String,
                                  function: 'pay_bill',
                                  args: {'p_bill': bill['id'], 'p_from': from.id},
                                ),
                              ),
                            ),
                    ),
                ]),
        ),
        if (data['topUp'] case final Json topUp)
          Section(
            title: t.topUp,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Text(
                  t.topUpBody(topUp['number'] as String, topUp['company'] as String),
                  style: context.text.bodyMedium,
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final choice in (topUp['choices'] as List).cast<Json>())
                      OutlinedButton(
                        onPressed: !online || from == null
                            ? null
                            : () => review(
                                _draft(
                                  company: topUp['company'] as String,
                                  number: topUp['number'] as String,
                                  amount: choice['amount'] as int,
                                  fee: choice['fee'] as int,
                                  total: choice['total'] as int,
                                  from: from,
                                  request: (key) => MoneyRequest(
                                    key: key,
                                    action: .topUp,
                                    amount: choice['total'] as int,
                                    name: topUp['company'] as String,
                                    function: 'top_up',
                                    args: {'p_from': from.id, 'p_amount': choice['amount']},
                                  ),
                                ),
                              ),
                        child: Text(
                          formatRupiah(choice['amount'] as int),
                          style: context.text.titleMedium!.money,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        if (paid.isNotEmpty)
          Section(
            title: t.billsPaid,
            child: RowList([
              for (final bill in paid)
                TapRow(
                  title: bill['company'] as String,
                  amount: formatRupiah(bill['total'] as int),
                  details: ['${kind(bill)}  ${bill['number']}'],
                  onTap: () => context.push('/slip/t${bill['transferId']}'),
                ),
            ]),
          ),
      ],
    );
  }
}
