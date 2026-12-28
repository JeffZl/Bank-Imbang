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

const _purposes = ['home', 'vehicle', 'education', 'business', 'other'];

String _purposeName(L10n t, String purpose) => switch (purpose) {
  'home' => t.purposeHome,
  'vehicle' => t.purposeVehicle,
  'education' => t.purposeEducation,
  'business' => t.purposeBusiness,
  _ => t.purposeOther,
};

/// Loans as a list, with what is still owed. Each opens its own screen.
class LoanList extends StatelessWidget {
  const LoanList(this.loans, {this.hidden = false, super.key});

  final List<Loan> loans;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return RowList([
      for (final loan in loans)
        TapRow(
          title: t.loanMonths(loan.months),
          amount: hidden
              ? 'Rp••••••'
              : formatRupiah(loan.status == 'paid' ? loan.amount : loan.principalLeft),
          details: [
            switch (loan.status) {
              'paid' => t.loanFinished(formatDate(context, loan.endedOn!)),
              'written_off' => t.loanWrittenOff,
              _ => t.loanPaidCount(loan.paid, loan.months),
            },
            if (loan.next case final next? when loan.daysLate == 0)
              t.loanNext(formatDate(context, next['dueOn'] as String)),
          ],
          onTap: () => context.push('/loans/${loan.id}'),
          child: loan.daysLate == 0
              ? null
              : Text(
                  t.loanLateTitle(loan.daysLate),
                  style: context.text.bodySmall!.copyWith(
                    color: context.colors.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
    ]);
  }
}

class LoansScreen extends ConsumerStatefulWidget {
  const LoansScreen({super.key});

  @override
  ConsumerState<LoansScreen> createState() => _LoansScreenState();
}

class _LoansScreenState extends ConsumerState<LoansScreen> {
  bool _busy = false;
  Json? _refusal;

  Future<void> _cancel(int id) async {
    setState(() {
      _busy = true;
      _refusal = null;
    });
    Json reply;
    try {
      // Cancelling twice changes nothing, so trying again is safe.
      reply = await ref.read(bankProvider).call('cancel_application', {'p_id': id});
    } on ApiException catch (error) {
      reply = {'code': error.problem.name};
    }
    if (!mounted) return;
    ref.invalidate(loansProvider);
    setState(() {
      _busy = false;
      _refusal = reply['code'] == 'ok' ? null : reply;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return FlowPage(
      title: t.loans,
      children: [
        AsyncBody(
          value: ref.watch(loansProvider),
          onRetry: () => ref.invalidate(loansProvider),
          builder: (data) {
            final loans = loansOf(data);
            final applications = (data['applications'] as List).cast<Json>();
            final open = applications.where((a) => a['status'] == 'review').firstOrNull;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 20,
              children: [
                if (open != null) _open(t, open, online),
                if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
                if (loans.isNotEmpty)
                  LoanList(loans)
                else if (applications.isEmpty)
                  StateMessage(kind: .empty, title: t.loanNone, body: t.loanNoneBody),
                if (applications.any((a) => a != open))
                  RowList([
                    for (final a in applications.where((a) => a != open))
                      TapRow(
                        title: t.loanApplication(formatRupiah(a['amount'] as int)),
                        amount: a['status'] == 'rejected' ? t.loanRejected : t.loanCancelled,
                        details: [
                          t.loanAppliedOn(formatDate(context, a['appliedOn'] as String)),
                          _purposeName(t, a['purpose'] as String),
                        ],
                      ),
                  ]),
                FilledButton(
                  onPressed: online ? () => context.push('/loans/new') : null,
                  child: Text(t.loanNew),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _open(L10n t, Json application, bool online) => StateMessage(
    kind: .waiting,
    title: '${t.loanApplication(formatRupiah(application['amount'] as int))}: ${t.loanInReview}',
    body:
        '${t.loanAppliedOn(formatDate(context, application['appliedOn'] as String))}. ${t.doneLoanApplyBody}',
    action: application['canCancel'] as bool
        ? OutlinedButton(
            onPressed: online && !_busy ? () => _cancel(application['id'] as int) : null,
            child: Text(t.loanCancel),
          )
        : null,
  );
}

/// First what a loan would cost, which commits to nothing. Then the application.
class NewLoanScreen extends ConsumerStatefulWidget {
  const NewLoanScreen({super.key});

  @override
  ConsumerState<NewLoanScreen> createState() => _NewLoanScreenState();
}

class _NewLoanScreenState extends ConsumerState<NewLoanScreen> {
  final _amount = TextEditingController();
  int? _months;

  /// The server's answer for this amount and term.
  Json? _quote;
  bool _schedule = false;
  bool _applying = false;
  String _purpose = _purposes.first;
  int? _account;
  int? _income;
  int? _debts;
  bool _busy = false;
  Json? _refusal;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<Json?> _ask(String function, Json args) async {
    setState(() {
      _busy = true;
      _refusal = null;
    });
    Json reply;
    try {
      reply = await ref.read(bankProvider).call(function, args);
    } on ApiException catch (error) {
      reply = {'code': error.problem.name};
    }
    if (!mounted) return null;
    setState(() {
      _busy = false;
      if (reply['code'] != 'ok') _refusal = reply;
    });
    return reply['code'] == 'ok' ? reply : null;
  }

  Future<void> _calculate(int months) async {
    final quote = await _ask('simulate_loan', {'p_amount': rupiahOf(_amount), 'p_months': months});
    if (mounted && quote != null) setState(() => _quote = quote);
  }

  Future<void> _check(
    Json data,
    Account account,
    int income,
    int debts,
    void Function(MoneyDraft) review,
  ) async {
    final quote = await _ask('review_loan', {
      'p_account': account.id,
      'p_amount': _quote!['amount'],
      'p_months': _quote!['months'],
      'p_income': income,
      'p_debts': debts,
    });
    if (mounted && quote != null) review(_draft(data, quote, account));
  }

  List<Widget> _cost(L10n t, Json quote) => [
    DetailRow(t.amountLabel, formatRupiah(quote['amount'] as int)),
    DetailRow(t.loanTermLabel, t.loanMonths(quote['months'] as int)),
    DetailRow(t.loanRateLabel, t.loanRate(formatRate(context, quote['rate'] as num))),
    const Divider(height: 16),
    DetailRow(t.loanInstallment, formatRupiah(quote['installment'] as int), strong: true),
    if (quote['last'] != quote['installment'])
      DetailRow(t.loanLast, formatRupiah(quote['last'] as int)),
    DetailRow(t.loanFirstDue, formatDate(context, quote['firstDue'] as String)),
    DetailRow(t.loanInterestTotal, formatRupiah(quote['interest'] as int)),
    DetailRow(t.loanTotal, formatRupiah(quote['total'] as int), strong: true),
  ];

  MoneyDraft _draft(Json data, Json quote, Account account) {
    final t = L10n.of(context);
    final amount = quote['amount'] as int;
    final shown = formatRupiah(amount);
    final purpose = _purpose;
    return MoneyDraft(
      heading: t.payReview,
      rows: [
        ..._cost(t, quote),
        const Divider(height: 16),
        DetailRow(t.loanPurpose, _purposeName(t, purpose)),
        DetailRow(t.loanAccount, account.number),
        DetailRow(
          t.loanRatio,
          t.loanRatioValue(
            formatRate(context, quote['ratio'] as num),
            formatRate(context, quote['maxRatio'] as num),
          ),
        ),
      ],
      notice: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          if (!(quote['fits'] as bool))
            StateMessage(kind: .error, title: t.loanRatioHighTitle, body: t.loanRatioHighBody),
          Text(
            t.loanNotice(data['lateDays'] as int, formatRupiah(data['lateFee'] as int)),
            style: context.text.bodyMedium,
          ),
        ],
      ),
      button: t.loanApply(shown),
      prompt: t.loanPinApply(shown),
      request: (key) => MoneyRequest(
        key: key,
        action: .loanApply,
        amount: amount,
        name: '',
        function: 'apply_for_loan',
        args: {
          'p_account': account.id,
          'p_amount': amount,
          'p_months': quote['months'],
          'p_purpose': purpose,
          'p_income': quote['income'],
          'p_debts': quote['otherDebts'],
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final data = ref.watch(loansProvider);
    return MoneyFlow(
      title: t.loanNew,
      onDone: () => leaveFlow(context),
      onBack: _applying
          ? () => setState(() {
              _applying = false;
              _refusal = null;
            })
          : null,
      builder: (review) => AsyncBody(
        value: data,
        onRetry: () => ref.invalidate(loansProvider),
        builder: (data) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 20,
          children: _applying ? _application(t, data, review) : _simulation(t, data),
        ),
      ),
    );
  }

  List<Widget> _simulation(L10n t, Json data) {
    final online = ref.watch(onlineProvider);
    final terms = [for (final term in data['terms'] as List) (term as Json)['months'] as int];
    final months = _months ?? (terms.contains(12) ? 12 : terms.first);
    // What was calculated no longer belongs to what is on screen.
    void change(VoidCallback set) => setState(() {
      set();
      _quote = null;
      _refusal = null;
    });
    return [
      AmountField(
        controller: _amount,
        helper: t.loanRange(
          formatRupiah(data['minimum'] as int),
          formatRupiah(data['maximum'] as int),
        ),
        onChanged: () => change(() {}),
      ),
      Choices<int>(
        title: t.loanTermLabel,
        value: months,
        options: {for (final term in terms) term: t.loanMonths(term)},
        onChanged: (value) => change(() => _months = value),
      ),
      if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
      if (_quote case final quote?) ...[
        Panel(child: Column(children: _cost(t, quote))),
        OutlinedButton(
          onPressed: () => setState(() => _schedule = !_schedule),
          child: Text(_schedule ? t.loanHideSchedule : t.loanShowSchedule),
        ),
        if (_schedule) _ScheduleList((quote['schedule'] as List).cast<Json>()),
        FilledButton(
          onPressed: online ? () => setState(() => _applying = true) : null,
          child: Text(t.loanContinue),
        ),
      ] else
        FilledButton(
          onPressed: _busy || !online || rupiahOf(_amount) == 0 ? null : () => _calculate(months),
          child: Text(_busy ? t.loading : t.loanCalculate),
        ),
    ];
  }

  List<Widget> _application(L10n t, Json data, void Function(MoneyDraft) review) {
    final online = ref.watch(onlineProvider);
    final accounts = accountsOf(data);
    final account = accounts.where((a) => a.id == _account).firstOrNull ?? accounts.firstOrNull;
    final incomes = (data['incomes'] as List).cast<int>();
    final debts = (data['debts'] as List).cast<int>();
    final income = _income ?? incomes[incomes.length ~/ 2];
    final debt = _debts ?? debts.first;
    void change(VoidCallback set) => setState(() {
      set();
      _refusal = null;
    });
    return [
      Choices<String>(
        title: t.loanPurpose,
        value: _purpose,
        options: {for (final purpose in _purposes) purpose: _purposeName(t, purpose)},
        onChanged: (value) => change(() => _purpose = value),
      ),
      if (accounts.length > 1)
        AccountChoices(
          title: t.loanAccount,
          accounts: accounts,
          value: account?.id,
          onChanged: (id) => change(() => _account = id),
        ),
      Text(t.loanInvented, style: context.text.bodyMedium),
      Choices<int>(
        title: t.loanIncome,
        value: income,
        options: {for (final value in incomes) value: formatRupiah(value)},
        onChanged: (value) => change(() => _income = value),
      ),
      Choices<int>(
        title: t.loanDebts,
        value: debt,
        options: {
          for (final value in debts) value: value == 0 ? t.loanNoDebts : formatRupiah(value),
        },
        onChanged: (value) => change(() => _debts = value),
      ),
      if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
      FilledButton(
        onPressed: _busy || !online || account == null
            ? null
            : () => _check(data, account, income, debt, review),
        child: Text(_busy ? t.loading : t.next),
      ),
    ];
  }
}

/// Every installment with its parts and what became of it.
class _ScheduleList extends StatelessWidget {
  const _ScheduleList(this.rows);

  final List<Json> rows;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return RowList([
      for (final row in rows)
        TapRow(
          title: t.loanNextLabel(row['number'] as int),
          amount: formatRupiah(row['total'] as int),
          details: [
            '${t.loanDue} ${formatDate(context, row['dueOn'] as String)}',
            if (row['lateFee'] == 0)
              t.rowParts(
                formatRupiah(row['principal'] as int),
                formatRupiah(row['interest'] as int),
              )
            else
              t.rowPartsLate(
                formatRupiah(row['principal'] as int),
                formatRupiah(row['interest'] as int),
                formatRupiah(row['lateFee'] as int),
              ),
          ],
          child: switch (row['status']) {
            'paid' => _state(
              context,
              row['settled'] as bool
                  ? t.rowSettled(formatDate(context, row['paidOn'] as String))
                  : t.rowPaid(formatDate(context, row['paidOn'] as String)),
              context.colors.success,
            ),
            'late' => _state(context, t.rowLate, context.colors.error),
            'next' => _state(context, t.rowNext, context.colors.primary),
            _ => null,
          },
        ),
    ]);
  }

  static Widget _state(BuildContext context, String text, Color color) => Text(
    text,
    style: context.text.bodySmall!.copyWith(color: color, fontWeight: FontWeight.w600),
  );
}

/// One loan: what is next, what is left, and paying it.
class LoanScreen extends ConsumerWidget {
  const LoanScreen({required this.id, super.key});

  final int? id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    final data = ref.watch(loansProvider);
    return MoneyFlow(
      title: t.loan,
      onDone: () => leaveFlow(context),
      builder: (review) => AsyncBody(
        value: data,
        onRetry: () => ref.invalidate(loansProvider),
        builder: (data) {
          final loan = loansOf(data).where((l) => l.id == id).firstOrNull;
          if (loan == null) {
            return StateMessage(kind: .empty, title: t.errLoanNotFound, body: t.loanNoneBody);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 20,
            children: _content(context, ref, loan, review),
          );
        },
      ),
    );
  }

  MoneyDraft _payment(BuildContext context, Loan loan, {required bool all}) {
    final t = L10n.of(context);
    final owed = (all ? loan.payoff : loan.next)!;
    final total = owed['total'] as int;
    final shown = formatRupiah(total);
    return MoneyDraft(
      heading: t.payReview,
      rows: [
        DetailRow(t.slipFrom, loan.account),
        DetailRow(t.slipTo, t.appName),
        if (!all) DetailRow(t.loan, t.loanNextLabel(owed['number'] as int)),
        const Divider(height: 16),
        DetailRow(t.loanPrincipal, formatRupiah(owed['principal'] as int)),
        DetailRow(t.loanInterest, formatRupiah(owed['interest'] as int)),
        if (owed['lateFee'] as int > 0)
          DetailRow(t.loanLateFee, formatRupiah(owed['lateFee'] as int)),
        DetailRow(t.slipTotal, shown, strong: true),
        DetailRow(t.arrival, t.arrivalNow),
      ],
      notice: all ? Text(t.loanPayoffNotice, style: context.text.bodyMedium) : null,
      button: all ? t.loanPayoffAmount(shown) : t.loanPay(shown),
      prompt: t.loanPinPay(shown),
      request: (key) => MoneyRequest(
        key: key,
        action: all ? .loanPayoff : .loanPay,
        amount: total,
        name: '',
        function: 'pay_loan',
        // The server refuses when this is no longer what is owed.
        args: {'p_loan': loan.id, 'p_from': loan.accountId, 'p_all': all, 'p_total': total},
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    WidgetRef ref,
    Loan loan,
    void Function(MoneyDraft) review,
  ) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    final next = loan.next;
    final mayPay = next?['mayPay'] == true;
    return [
      if (loan.daysLate > 0)
        StateMessage(kind: .error, title: t.loanLateTitle(loan.daysLate), body: t.loanLateBody),
      if (loan.status == 'written_off')
        StateMessage(kind: .error, title: t.loanWrittenOff, body: t.loanWrittenOffBody),
      if (loan.status == 'paid')
        StateMessage(
          kind: .done,
          title: t.doneLoanPayoff,
          body: t.loanFinished(formatDate(context, loan.endedOn!)),
        ),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text(t.loanPrincipalLeft, style: context.text.bodySmall),
            Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatRupiah(loan.principalLeft),
                  style: context.text.displayLarge!.money,
                ),
              ),
            ),
            Text(t.loanPaidCount(loan.paid, loan.months), style: context.text.bodySmall),
            const Divider(height: 16),
            DetailRow(t.loan, formatRupiah(loan.amount)),
            DetailRow(t.loanRateLabel, t.loanRate(formatRate(context, loan.rate))),
            DetailRow(t.loanInstallment, formatRupiah(loan.installment)),
            DetailRow(t.loanStarted, formatDate(context, loan.startedOn)),
            DetailRow(t.loanAccount, loan.account),
          ],
        ),
      ),
      if (next != null) ...[
        FilledButton(
          onPressed: online && mayPay ? () => review(_payment(context, loan, all: false)) : null,
          child: Text(t.loanPay(formatRupiah(next['total'] as int))),
        ),
        if (!mayPay && loan.paid > 0)
          Text(
            // From the day the one before it was due.
            t.loanTooEarly(formatDate(context, loan.schedule[loan.paid - 1]['dueOn'] as String)),
            style: context.text.bodyMedium,
          ),
        OutlinedButton(
          onPressed: online ? () => review(_payment(context, loan, all: true)) : null,
          child: Text(t.loanPayoff),
        ),
      ],
      Section(title: t.loanSchedule, child: _ScheduleList(loan.schedule)),
    ];
  }
}
