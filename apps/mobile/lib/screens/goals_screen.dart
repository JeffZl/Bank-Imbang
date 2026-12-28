import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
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

/// How far a goal is. The server works out the percentage.
class GoalBar extends StatelessWidget {
  const GoalBar(this.goal, {super.key});

  final Goal goal;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: LinearProgressIndicator(
        value: goal.percent / 100,
        minHeight: 8,
        color: context.colors.primary,
        backgroundColor: context.colors.primarySubtle,
      ),
    ),
  );
}

/// Goals as a list. Each opens its own screen.
class GoalList extends StatelessWidget {
  const GoalList(this.goals, {this.hidden = false, super.key});

  final List<Goal> goals;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return RowList([
      for (final goal in goals)
        TapRow(
          title: goal.name,
          amount: hidden ? 'Rp••••••' : formatRupiah(goal.saved),
          details: [if (!hidden) t.goalProgress('${goal.percent}', formatRupiah(goal.target))],
          onTap: () => context.push('/goals/${goal.id}'),
          child: Padding(padding: const EdgeInsets.only(top: 8), child: GoalBar(goal)),
        ),
    ]);
  }
}

class GoalsScreen extends ConsumerStatefulWidget {
  const GoalsScreen({super.key});

  @override
  ConsumerState<GoalsScreen> createState() => _GoalsScreenState();
}

class _GoalsScreenState extends ConsumerState<GoalsScreen> {
  final _name = TextEditingController();
  final _target = TextEditingController();
  bool _creating = false;
  bool _busy = false;
  Json? _refusal;

  /// Kept until the server answers, so trying again never makes two.
  String _key = newRequestKey();

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    super.dispose();
  }

  void _show({required bool form}) => setState(() {
    _creating = form;
    _refusal = null;
  });

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _refusal = null;
    });
    Json reply;
    try {
      reply = await ref.read(bankProvider).call('create_goal', {
        'p_key': _key,
        'p_name': _name.text.trim(),
        'p_target': rupiahOf(_target),
      });
    } on ApiException catch (error) {
      reply = {'code': error.problem.name};
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (reply['code'] == 'offline') {
        _refusal = reply;
        return;
      }
      _key = newRequestKey();
      if (reply['code'] == 'ok') {
        _creating = false;
        _name.clear();
        _target.clear();
      } else {
        _refusal = reply;
      }
    });
    ref
      ..invalidate(goalsProvider)
      ..invalidate(homeProvider);
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return PopScope(
      canPop: !_creating,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _show(form: false);
      },
      child: FlowPage(
        title: _creating ? t.goalNew : t.goals,
        onBack: _creating ? () => _show(form: false) : null,
        children: [
          if (_creating)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 20,
              children: [
                TextField(
                  controller: _name,
                  autofocus: true,
                  inputFormatters: [LengthLimitingTextInputFormatter(40)],
                  decoration: InputDecoration(labelText: t.goalName),
                  onChanged: (_) => setState(() => _refusal = null),
                ),
                AmountField(
                  controller: _target,
                  label: t.goalTarget,
                  onChanged: () => setState(() => _refusal = null),
                ),
                if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
                FilledButton(
                  onPressed: _busy || !online || _name.text.trim().isEmpty || rupiahOf(_target) == 0
                      ? null
                      : _create,
                  child: Text(_busy ? t.loading : t.goalNew),
                ),
              ],
            )
          else
            AsyncBody(
              value: ref.watch(goalsProvider),
              onRetry: () => ref.invalidate(goalsProvider),
              builder: (data) {
                final goals = goalsOf(data);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 20,
                  children: [
                    if (goals.isEmpty)
                      StateMessage(kind: .empty, title: t.goalNone, body: t.goalNoneBody)
                    else
                      GoalList(goals),
                    if (goals.length >= (data['maximum'] as int))
                      Text(t.errTooManyGoals, style: context.text.bodyMedium)
                    else
                      FilledButton(
                        onPressed: online ? () => _show(form: true) : null,
                        child: Text(t.goalNew),
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

/// One goal: put money aside, take it back, or close it.
class GoalScreen extends ConsumerStatefulWidget {
  const GoalScreen({required this.id, super.key});

  final int? id;

  @override
  ConsumerState<GoalScreen> createState() => _GoalScreenState();
}

class _GoalScreenState extends ConsumerState<GoalScreen> {
  final _amount = TextEditingController();
  int? _account;

  /// "in" or "out" while the amount is being typed.
  String? _action;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _choose(String? action) => setState(() {
    _action = action;
    _amount.clear();
  });

  MoneyDraft _draft(Goal goal, Account account, String action) {
    final t = L10n.of(context);
    // Closing returns everything, as much as the server says is there.
    final amount = action == 'close' ? goal.saved : rupiahOf(_amount);
    final shown = formatRupiah(amount);
    final (button, prompt, kind) = switch (action) {
      'in' => (t.goalAddAmount(shown), t.goalPinIn(shown, goal.name), MoneyAction.goalIn),
      'out' => (t.goalTakeAmount(shown), t.goalPinOut(shown, goal.name), MoneyAction.goalOut),
      _ => (t.goalClose, t.goalPinClose(goal.name), MoneyAction.goalClose),
    };
    return MoneyDraft(
      heading: t.payReview,
      rows: [
        DetailRow(t.slipFrom, action == 'in' ? account.number : goal.name),
        DetailRow(t.slipTo, action == 'in' ? goal.name : account.number, strong: true),
        const Divider(height: 16),
        DetailRow(t.amountLabel, shown),
        DetailRow(t.slipFee, t.free),
        DetailRow(t.arrival, t.arrivalNow),
      ],
      notice: action == 'close' ? Text(t.goalCloseBody, style: context.text.bodyMedium) : null,
      button: button,
      prompt: prompt,
      request: (key) => MoneyRequest(
        key: key,
        action: kind,
        amount: amount,
        name: goal.name,
        function: 'move_goal',
        args: {
          'p_goal': goal.id,
          'p_account': account.id,
          'p_action': action,
          'p_amount': action == 'close' ? null : amount,
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final data = ref.watch(goalsProvider);
    final goal = data.value == null
        ? null
        : goalsOf(data.value!).where((g) => g.id == widget.id).firstOrNull;
    return MoneyFlow(
      title: goal?.name ?? t.goals,
      onDone: () => goal == null ? leaveFlow(context) : _choose(null),
      onBack: _action == null ? null : () => _choose(null),
      builder: (review) => AsyncBody(
        value: data,
        onRetry: () => ref.invalidate(goalsProvider),
        builder: (data) => goal == null
            ? StateMessage(kind: .empty, title: t.errGoalNotFound, body: t.goalNoneBody)
            : _build(t, goal, accountsOf(data), review),
      ),
    );
  }

  Widget _build(L10n t, Goal goal, List<Account> accounts, void Function(MoneyDraft) review) {
    final online = ref.watch(onlineProvider);
    final account = accounts.where((a) => a.id == _account).firstOrNull ?? accounts.firstOrNull;
    final ready = online && account != null;
    final choice = AccountChoices(
      accounts: accounts,
      value: account?.id,
      title: _action == 'in' ? t.fromAccount : t.toAccount,
      onChanged: (id) => setState(() => _account = id),
    );
    if (_action case final action?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 20,
        children: [
          Text(action == 'in' ? t.goalAdd : t.goalTake, style: context.text.titleLarge),
          if (accounts.length > 1) choice,
          AmountField(
            controller: _amount,
            autofocus: true,
            helper: action == 'in'
                ? account == null
                      ? null
                      : '${t.availableBalance} ${formatRupiah(account.available)}'
                : '${t.goalSaved} ${formatRupiah(goal.saved)}',
            onChanged: () => setState(() {}),
          ),
          FilledButton(
            onPressed: ready && rupiahOf(_amount) > 0
                ? () => review(_draft(goal, account, action))
                : null,
            child: Text(t.next),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text(t.goalSaved, style: context.text.bodySmall),
              Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(formatRupiah(goal.saved), style: context.text.displayLarge!.money),
                ),
              ),
              GoalBar(goal),
              Text(t.goalProgress('${goal.percent}', formatRupiah(goal.target))),
              DetailRow(t.goalLeft, formatRupiah(goal.left)),
            ],
          ),
        ),
        FilledButton(onPressed: ready ? () => _choose('in') : null, child: Text(t.goalAdd)),
        OutlinedButton(
          onPressed: ready && goal.saved > 0 ? () => _choose('out') : null,
          child: Text(t.goalTake),
        ),
        Section(
          title: t.goalClose,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Text(t.goalCloseBody, style: context.text.bodyMedium),
              if (accounts.length > 1) choice,
              OutlinedButton(
                onPressed: ready ? () => review(_draft(goal, account, 'close')) : null,
                child: Text(t.goalClose),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
