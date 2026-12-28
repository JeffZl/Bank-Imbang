import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../money.dart';
import '../theme/theme.dart';
import '../transfer.dart';
import '../widgets/amount_field.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/money_flow.dart';
import '../widgets/screen.dart';
import '../widgets/states.dart';

/// What happens on the last day, in the order they are offered.
const _ends = ['payout', 'renew_principal', 'renew_all'];

String _endName(L10n t, String end) => switch (end) {
  'renew_principal' => t.depositRenew,
  'renew_all' => t.depositRenewAll,
  _ => t.depositPayout,
};

/// Deposits as a list. Each opens its own screen.
class DepositList extends StatelessWidget {
  const DepositList(this.deposits, {this.hidden = false, super.key});

  final List<Deposit> deposits;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return RowList([
      for (final d in deposits)
        TapRow(
          title: t.depositTerm(d.months),
          amount: hidden ? 'Rp••••••' : formatRupiah(d.amount),
          details: [
            t.depositRate(formatRate(context, d.rate)),
            t.depositUntil(formatDate(context, d.maturesOn)),
          ],
          onTap: () => context.push('/deposits/${d.id}'),
        ),
    ]);
  }
}

class DepositsScreen extends ConsumerWidget {
  const DepositsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return FlowPage(
      title: t.deposits,
      children: [
        AsyncBody(
          value: ref.watch(depositsProvider),
          onRetry: () => ref.invalidate(depositsProvider),
          builder: (data) {
            final deposits = depositsOf(data);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 20,
              children: [
                if (deposits.isEmpty)
                  StateMessage(kind: .empty, title: t.depositNone, body: t.depositNoneBody)
                else
                  DepositList(deposits),
                if (deposits.length >= (data['maximum'] as int))
                  Text(t.errTooManyDeposits, style: context.text.bodyMedium)
                else
                  FilledButton(
                    onPressed: online ? () => context.push('/deposits/new') : null,
                    child: Text(t.depositNew),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Amount, term, and what happens at the end. The server says what it earns.
class NewDepositScreen extends ConsumerStatefulWidget {
  const NewDepositScreen({super.key});

  @override
  ConsumerState<NewDepositScreen> createState() => _NewDepositScreenState();
}

class _NewDepositScreenState extends ConsumerState<NewDepositScreen> {
  final _amount = TextEditingController();
  int? _account;
  int? _months;
  String _end = _ends.first;
  bool _busy = false;
  Json? _refusal;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _check(Account account, int months, void Function(MoneyDraft) review) async {
    setState(() {
      _busy = true;
      _refusal = null;
    });
    Json reply;
    try {
      reply = await ref.read(bankProvider).call('review_deposit', {
        'p_from': account.id,
        'p_amount': rupiahOf(_amount),
        'p_months': months,
      });
    } on ApiException catch (error) {
      reply = {'code': error.problem.name};
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (reply['code'] != 'ok') _refusal = reply;
    });
    if (reply['code'] == 'ok') review(_draft(reply, account));
  }

  MoneyDraft _draft(Json quote, Account account) {
    final t = L10n.of(context);
    final amount = quote['amount'] as int;
    final shown = formatRupiah(amount);
    final (months, end) = (quote['months'] as int, _end);
    return MoneyDraft(
      heading: t.payReview,
      rows: [
        DetailRow(t.slipFrom, account.number),
        DetailRow(t.amountLabel, shown, strong: true),
        DetailRow(t.depositTermLabel, t.depositTerm(months)),
        DetailRow(t.depositRateLabel, t.depositRate(formatRate(context, quote['rate'] as num))),
        const Divider(height: 16),
        DetailRow(t.depositMatures, formatDate(context, quote['maturesOn'] as String)),
        DetailRow(t.kindInterest, '+${formatRupiah(quote['interest'] as int)}'),
        DetailRow(t.slipTax, '-${formatRupiah(quote['tax'] as int)}'),
        DetailRow(t.depositTotal, formatRupiah(quote['total'] as int), strong: true),
        DetailRow(t.depositEndLabel, _endName(t, end)),
      ],
      notice: Text(
        t.depositEarlyNotice(formatRupiah(quote['penalty'] as int)),
        style: context.text.bodyMedium,
      ),
      button: t.depositOpen(shown),
      prompt: t.depositPin(shown),
      request: (key) => MoneyRequest(
        key: key,
        action: .depositOpen,
        amount: amount,
        name: '',
        function: 'open_deposit',
        args: {'p_from': account.id, 'p_amount': amount, 'p_months': months, 'p_at_maturity': end},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final data = ref.watch(depositsProvider);
    return MoneyFlow(
      title: t.depositNew,
      onDone: () => leaveFlow(context),
      builder: (review) => AsyncBody(
        value: data,
        onRetry: () => ref.invalidate(depositsProvider),
        builder: (data) => _form(t, data, review),
      ),
    );
  }

  Widget _form(L10n t, Json data, void Function(MoneyDraft) review) {
    final online = ref.watch(onlineProvider);
    final accounts = accountsOf(data);
    final account = accounts.where((a) => a.id == _account).firstOrNull ?? accounts.firstOrNull;
    final terms = (data['terms'] as List).cast<Json>();
    final months = _months ?? terms.first['months'] as int;
    void change(VoidCallback set) => setState(() {
      set();
      _refusal = null;
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        AccountChoices(
          accounts: accounts,
          value: account?.id,
          onChanged: (id) => change(() => _account = id),
        ),
        AmountField(
          controller: _amount,
          helper: [
            t.depositMinimum(formatRupiah(data['minimum'] as int)),
            if (account != null) '${t.availableBalance} ${formatRupiah(account.available)}',
          ].join('\n'),
          onChanged: () => change(() {}),
        ),
        Choices<int>(
          title: t.depositTermLabel,
          value: months,
          options: {
            for (final term in terms)
              term['months'] as int:
                  '${t.depositTerm(term['months'] as int)}\n'
                  '${t.depositRate(formatRate(context, term['rate'] as num))}',
          },
          onChanged: (value) => change(() => _months = value),
        ),
        Choices<String>(
          title: t.depositEndLabel,
          value: _end,
          options: {for (final end in _ends) end: _endName(t, end)},
          onChanged: (value) => change(() => _end = value),
        ),
        if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
        FilledButton(
          onPressed: _busy || !online || account == null || rupiahOf(_amount) == 0
              ? null
              : () => _check(account, months, review),
          child: Text(_busy ? t.loading : t.next),
        ),
      ],
    );
  }
}

/// One deposit: what it earns, what happens at the end, and leaving early.
class DepositScreen extends ConsumerStatefulWidget {
  const DepositScreen({required this.id, super.key});

  final int? id;

  @override
  ConsumerState<DepositScreen> createState() => _DepositScreenState();
}

class _DepositScreenState extends ConsumerState<DepositScreen> {
  bool _busy = false;
  Json? _refusal;

  Future<void> _setEnd(Deposit deposit, String end) async {
    setState(() {
      _busy = true;
      _refusal = null;
    });
    Json reply;
    try {
      // Choosing the same again changes nothing, so trying again is safe.
      reply = await ref.read(bankProvider).call('set_deposit_end', {
        'p_deposit': deposit.id,
        'p_at_maturity': end,
      });
    } on ApiException catch (error) {
      reply = {'code': error.problem.name};
    }
    if (!mounted) return;
    ref
      ..invalidate(depositsProvider)
      ..invalidate(homeProvider);
    setState(() {
      _busy = false;
      _refusal = reply['code'] == 'ok' ? null : reply;
    });
  }

  MoneyDraft _withdrawal(Deposit deposit) {
    final t = L10n.of(context);
    final quote = deposit.withdraw;
    int of(String key) => quote[key] as int;
    final early = quote['early'] as bool;
    final total = of('total');
    final shown = formatRupiah(total);
    return MoneyDraft(
      heading: t.payReview,
      rows: [
        DetailRow(t.slipTo, deposit.payout),
        DetailRow(t.amountLabel, formatRupiah(of('amount'))),
        if (early) ...[
          DetailRow(t.depositPenalty, '-${formatRupiah(of('penalty'))}'),
          DetailRow(t.depositLost, formatRupiah(of('lost'))),
        ] else ...[
          DetailRow(t.kindInterest, '+${formatRupiah(of('interest'))}'),
          DetailRow(t.slipTax, '-${formatRupiah(of('tax'))}'),
        ],
        const Divider(height: 16),
        DetailRow(t.depositReceive, shown, strong: true),
        DetailRow(t.arrival, t.arrivalNow),
      ],
      notice: early
          ? StateMessage(
              kind: .waiting,
              title: t.depositEarlyTitle,
              body: t.depositEarlyBody(formatDate(context, deposit.maturesOn)),
            )
          : null,
      button: t.depositWithdrawAmount(shown),
      prompt: t.depositPinOut(shown),
      request: (key) => MoneyRequest(
        key: key,
        action: .depositOut,
        amount: total,
        name: '',
        function: 'withdraw_deposit',
        // The server refuses when this is no longer what the customer gets.
        args: {'p_deposit': deposit.id, 'p_total': total},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final data = ref.watch(depositsProvider);
    final deposit = data.value == null
        ? null
        : depositsOf(data.value!).where((d) => d.id == widget.id).firstOrNull;
    return MoneyFlow(
      title: t.deposit,
      onDone: () => leaveFlow(context),
      builder: (review) => AsyncBody(
        value: data,
        onRetry: () => ref.invalidate(depositsProvider),
        builder: (_) => deposit == null
            ? StateMessage(kind: .empty, title: t.errDepositNotFound, body: t.depositNoneBody)
            : _build(t, deposit, review),
      ),
    );
  }

  Widget _build(L10n t, Deposit deposit, void Function(MoneyDraft) review) {
    final online = ref.watch(onlineProvider);
    final frozen = deposit.status != 'active';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        if (frozen) StateMessage(kind: .error, title: t.statusFrozen, body: t.frozenNotice),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text(t.depositTerm(deposit.months), style: context.text.bodySmall),
              Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    formatRupiah(deposit.amount),
                    style: context.text.displayLarge!.money,
                  ),
                ),
              ),
              DetailRow(t.accountNumber, deposit.number),
              DetailRow(t.depositRateLabel, t.depositRate(formatRate(context, deposit.rate))),
              DetailRow(t.depositStarted, formatDate(context, deposit.startsOn)),
              DetailRow(t.depositMatures, formatDate(context, deposit.maturesOn), strong: true),
              if (deposit.renewals > 0) DetailRow(t.depositRenewals, '${deposit.renewals}'),
              const Divider(height: 16),
              DetailRow(t.depositEarned, formatRupiah(deposit.earned)),
              DetailRow(t.depositInterestAtEnd, formatRupiah(deposit.interest)),
              DetailRow(t.slipTax, '-${formatRupiah(deposit.tax)}'),
              DetailRow(t.depositPayoutAccount, deposit.payout),
            ],
          ),
        ),
        Choices<String>(
          title: t.depositEndLabel,
          value: deposit.atMaturity,
          options: {for (final end in _ends) end: _endName(t, end)},
          onChanged: (end) {
            if (online && !_busy) _setEnd(deposit, end);
          },
        ),
        if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
        OutlinedButton(
          onPressed: online && !frozen ? () => review(_withdrawal(deposit)) : null,
          child: Text(deposit.withdraw['early'] as bool ? t.depositEarly : t.depositWithdraw),
        ),
      ],
    );
  }
}
