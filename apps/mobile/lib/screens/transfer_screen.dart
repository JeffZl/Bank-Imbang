import 'package:flutter/services.dart';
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
import '../widgets/layout.dart';
import '../widgets/money_flow.dart';
import '../widgets/states.dart';

final _optionsProvider = FutureProvider.autoDispose<Json>((ref) async {
  await readySandbox(ref);
  final reply = await ref.read(bankProvider).call('transfer_options');
  if (reply['code'] != 'ok') throw const ApiException(.failed);
  return reply;
});

/// "bank" is the other bank's code and "bankName" its name. Null: an account here.
typedef _Recipient = ({String name, String number, String? bank, String? bankName});

/// What a scanned code says: who is paid, and maybe how much.
typedef ScannedRecipient = ({String name, String number, int? amount});

/// Recipient, amount, review, PIN, result. One main action at a time.
class TransferScreen extends ConsumerStatefulWidget {
  const TransferScreen({this.scanned, this.scheduled = false, super.key});

  final ScannedRecipient? scanned;

  /// Sets up a transfer for later instead of sending one now.
  final bool scheduled;

  @override
  ConsumerState<TransferScreen> createState() => _TransferScreenState();
}

class _TransferScreenState extends ConsumerState<TransferScreen> {
  final _number = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();

  bool _busy = false;

  /// Why the current step was refused.
  Json? _refusal;

  /// Null while it is being chosen, which is the first step.
  _Recipient? _recipient;

  /// The bank of the number being typed.
  String? _bank;

  /// How it travels to another bank.
  String _kind = 'instant';
  int? _from;

  /// For a scheduled one.
  String _repeat = 'monthly';
  String? _date;

  @override
  void initState() {
    super.initState();
    if (widget.scanned case final scanned?) {
      _recipient = (name: scanned.name, number: scanned.number, bank: null, bankName: null);
      if (scanned.amount case final amount?) _amount.text = typedRupiah(amount);
    }
  }

  @override
  void dispose() {
    _number.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  String get _sentAs => _recipient?.bank == null ? 'internal' : _kind;

  int get _rupiah => rupiahOf(_amount);

  /// Asks the server, shows its refusal, or continues with its answer.
  Future<void> _ask(String function, Json args, void Function(Json reply) onOk) async {
    if (_busy) return;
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
    if (!mounted) return;
    setState(() {
      _busy = false;
      reply['code'] == 'ok' ? onOk(reply) : _refusal = reply;
    });
  }

  void _checkNumber(Json options) {
    final accounts = options['accounts'] as List;
    // With one account, sending to it can only be a mistake.
    if (_bank == null &&
        accounts.length == 1 &&
        (accounts.single as Json)['number'] == _number.text) {
      setState(() => _refusal = const {'code': 'same_account'});
      return;
    }
    _ask('find_recipient', {'p_number': _number.text, 'p_bank': _bank}, (reply) {
      _recipient = _known({...reply, 'bank': _bank}, options);
    });
  }

  /// From one of the server's lists, or its answer to a number.
  _Recipient _known(Json json, Json options) {
    final bank = json['bank'] as String?;
    return (
      name: json['name'] as String,
      number: json['number'] as String,
      bank: bank,
      bankName: bank == null ? null : _bankNames(options)[bank],
    );
  }

  Map<String, String> _bankNames(Json options) => {
    for (final b in options['banks'] as List) (b as Json)['code'] as String: b['name'] as String,
  };

  void _choose(_Recipient recipient) => setState(() {
    _recipient = recipient;
    _refusal = null;
  });

  Json get _what => {
    'p_from': _from,
    'p_to_number': _recipient!.number,
    'p_amount': _rupiah,
    'p_kind': _sentAs,
    'p_bank': _recipient!.bank,
  };

  void _checkAmount(void Function(MoneyDraft) review) => widget.scheduled
      ? _ask('review_schedule', {
          ..._what,
          'p_repeat': _repeat,
          'p_date': _date,
        }, (reply) => review(_schedule(reply)))
      : _ask('review_transfer', _what, (reply) => review(_transfer(reply)));

  List<Widget> _details(L10n t, Json review) {
    final fee = review['fee'] as int;
    return [
      DetailRow(t.recipient, _recipient!.name, strong: true),
      DetailRow(t.accountNumber, _recipient!.number),
      DetailRow(t.bank, _recipient!.bankName ?? t.appName),
      if (_recipient!.bank != null) DetailRow(t.transferMethod, methodName(t, _kind)),
      const Divider(height: 16),
      DetailRow(t.amountLabel, formatRupiah(_rupiah)),
      DetailRow(t.slipFee, fee == 0 ? t.free : formatRupiah(fee)),
      DetailRow(t.slipTotal, formatRupiah(review['total'] as int), strong: true),
    ];
  }

  MoneyDraft _transfer(Json review) {
    final t = L10n.of(context);
    final needsReview = review['review'] as bool;
    final (amount, name) = (_rupiah, _recipient!.name);
    final note = _note.text.trim();
    final args = {..._what, 'p_note': note};
    return MoneyDraft(
      heading: t.reviewTitle,
      rows: [
        ..._details(t, review),
        DetailRow(t.arrival, needsReview ? t.arrivalReview : _arrival(t, _sentAs)),
        if (note.isNotEmpty) DetailRow(t.slipNote, note),
      ],
      notice: needsReview
          ? StateMessage(kind: .waiting, title: t.arrivalReview, body: t.reviewNotice)
          : null,
      button: t.sendAmount(formatRupiah(amount)),
      prompt: t.pinPrompt(formatRupiah(amount), name),
      request: (key) => MoneyRequest(
        key: key,
        action: .transfer,
        amount: amount,
        name: name,
        function: 'request_transfer',
        args: args,
      ),
    );
  }

  MoneyDraft _schedule(Json review) {
    final t = L10n.of(context);
    final (amount, name) = (_rupiah, _recipient!.name);
    final note = _note.text.trim();
    final args = {..._what, 'p_note': note, 'p_repeat': _repeat, 'p_date': _date};
    final dates = [for (final d in review['dates'] as List) formatDate(context, d as String)];
    return MoneyDraft(
      heading: t.payReview,
      rows: [
        ..._details(t, review),
        const Divider(height: 16),
        DetailRow(t.scheduleRepeat, repeatName(t, _repeat)),
        DetailRow(t.scheduleFirst, dates.first),
        if (dates.length > 1) DetailRow(t.scheduleAfter, dates.skip(1).join('\n')),
        if (note.isNotEmpty) DetailRow(t.slipNote, note),
      ],
      button: t.scheduleCreate(formatRupiah(amount)),
      prompt: t.schedulePin(formatRupiah(amount), name),
      request: (key) => MoneyRequest(
        key: key,
        action: .schedule,
        amount: amount,
        name: name,
        function: 'create_schedule',
        args: args,
      ),
    );
  }

  Future<void> _pickDate(String today) async {
    final first = DateTime.parse(today);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_date ?? today),
      firstDate: first,
      lastDate: DateTime(first.year, first.month, first.day + 365),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date = picked.toIso8601String().substring(0, 10);
      _refusal = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final options = ref.watch(_optionsProvider);
    return MoneyFlow(
      title: widget.scheduled ? t.scheduleNew : t.transfer,
      onDone: () => context.go('/home'),
      onBack: _recipient == null
          ? null
          : () => setState(() {
              _recipient = null;
              _refusal = null;
            }),
      builder: (review) => AsyncBody(
        value: options,
        onRetry: () => ref.invalidate(_optionsProvider),
        rows: 5,
        builder: (options) => _buildStep(t, options, review),
      ),
    );
  }

  Widget _buildStep(L10n t, Json options, void Function(MoneyDraft) review) {
    final online = ref.watch(onlineProvider);
    final accounts = accountsOf(options);
    _from ??= accounts.firstOrNull?.id;
    _date ??= options['today'] as String?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        Semantics(
          header: true,
          child: Text(
            _recipient == null ? t.recipientTitle : t.amountTitle,
            style: context.text.titleLarge,
          ),
        ),
        ..._recipient == null
            ? _recipientStep(t, options, online)
            : _amountStep(t, options, accounts, online, review),
      ],
    );
  }

  String? get _message => _refusal == null ? null : replyMessage(context, _refusal!);

  List<Widget> _recipientStep(L10n t, Json options, bool online) {
    final recipients = [for (final r in options['recipients'] as List) r as Json];
    final banks = _bankNames(options);
    return [
      DropdownButtonFormField<String?>(
        initialValue: _bank,
        isExpanded: true,
        decoration: InputDecoration(labelText: t.bank),
        items: [
          DropdownMenuItem(child: Text(t.appName)),
          for (final MapEntry(key: code, value: name) in banks.entries)
            DropdownMenuItem(value: code, child: Text(name)),
        ],
        onChanged: (code) => setState(() {
          _bank = code;
          _refusal = null;
        }),
      ),
      TextField(
        controller: _number,
        autofocus: recipients.isEmpty,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(10),
        ],
        decoration: InputDecoration(labelText: t.accountNumber, errorText: _message),
        onChanged: (_) => setState(() => _refusal = null),
        onSubmitted: (_) => _number.text.isEmpty ? null : _checkNumber(options),
      ),
      FilledButton(
        onPressed: _busy || !online || _number.text.isEmpty ? null : () => _checkNumber(options),
        child: Text(_busy ? t.loading : t.check),
      ),
      Section(
        title: t.savedRecipients,
        child: recipients.isEmpty
            ? Text(t.noRecipients, style: context.text.bodyMedium)
            : Panel(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final (i, recipient) in recipients.indexed) ...[
                      if (i > 0) const Divider(),
                      ListTile(
                        title: Text(recipient['name'] as String, style: context.text.bodyLarge),
                        subtitle: Text(
                          '${banks[recipient['bank']] ?? t.appName}  ${recipient['number']}',
                          style: context.text.bodySmall!.money.copyWith(
                            color: context.colors.mutedText,
                          ),
                        ),
                        trailing: IconButton(
                          tooltip: t.removeRecipient(recipient['name'] as String),
                          icon: const Icon(Icons.close),
                          onPressed: _busy || !online
                              ? null
                              : () => _ask('remove_recipient', {
                                  'p_id': recipient['id'],
                                }, (_) => ref.invalidate(_optionsProvider)),
                        ),
                        onTap: () => _choose(_known(recipient, options)),
                      ),
                    ],
                  ],
                ),
              ),
      ),
      Section(
        title: t.demoRecipients,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(t.demoRecipientsBody, style: context.text.bodyMedium),
            Panel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final (i, demo)
                      in (options['demoRecipients'] as List).cast<Json>().indexed) ...[
                    if (i > 0) const Divider(),
                    ListTile(
                      title: Text(switch (demo['outcome']) {
                        'slow' => t.demoSlow,
                        'reject' => t.demoReject,
                        'silent' => t.demoSilent,
                        _ => t.demoAccept,
                      }, style: context.text.bodyLarge),
                      subtitle: Text(
                        '${demo['name']}, ${banks[demo['bank']]}',
                        style: context.text.bodySmall!.copyWith(color: context.colors.mutedText),
                      ),
                      onTap: () => _choose(_known(demo, options)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }

  String _arrival(L10n t, String kind) => switch (kind) {
    'internal' => t.arrivalNow,
    'clearing' => t.arrivalBatch,
    _ => t.arrivalSeconds,
  };

  List<Widget> _amountStep(
    L10n t,
    Json options,
    List<Account> accounts,
    bool online,
    void Function(MoneyDraft) review,
  ) {
    final from = accounts.where((a) => a.id == _from).firstOrNull;
    final kinds = [
      for (final k in (options['kinds'] as List).cast<Json>())
        // Always needs a supervisor, so it cannot run by itself.
        if (!widget.scheduled || k['kind'] != 'high_value') k,
    ];
    final ownLeft = options['ownLeft'] as int?;
    final maximum = kinds.where((k) => k['kind'] == _sentAs).firstOrNull?['maximum'] as int?;
    return [
      _RecipientCard(_recipient!),
      AccountChoices(
        accounts: accounts,
        value: _from,
        onChanged: (id) => setState(() {
          _from = id;
          _refusal = null;
        }),
      ),
      if (_recipient!.bank != null)
        Choices<String>(
          title: t.transferMethod,
          value: _kind,
          options: {
            for (final kind in kinds)
              kind['kind'] as String: [
                methodName(t, kind['kind'] as String),
                t.methodDetail(
                  formatRupiah(kind['fee'] as int),
                  _arrival(t, kind['kind'] as String),
                ),
                if (kind['minimum'] case final int minimum)
                  t.methodFrom(
                    formatRupiah(minimum),
                    kind['opensAt'] as String,
                    kind['closesAt'] as String,
                  ),
              ].join('\n'),
          },
          onChanged: (kind) => setState(() {
            _kind = kind;
            _refusal = null;
          }),
        ),
      AmountField(
        controller: _amount,
        autofocus: true,
        error: _message,
        helper: [
          if (from != null) '${t.availableBalance} ${formatRupiah(from.available)}',
          // The bank's daily limit is for accounts here. The others have one per
          // transfer. The customer's own limit covers all of them.
          if (_recipient!.bank == null)
            t.dailyLeft(formatRupiah(options['dailyLeft'] as int))
          else if (maximum != null)
            t.methodMaximum(formatRupiah(maximum)),
          if (_recipient!.bank != null && ownLeft != null) t.ownLeft(formatRupiah(ownLeft)),
        ].join('\n'),
        onChanged: () => setState(() => _refusal = null),
      ),
      if (widget.scheduled) ...[
        Choices<String>(
          title: t.scheduleRepeat,
          value: _repeat,
          options: {'once': t.repeatOnce, 'weekly': t.repeatWeekly, 'monthly': t.repeatMonthlyNote},
          onChanged: (repeat) => setState(() => _repeat = repeat),
        ),
        Section(
          title: t.scheduleFirst,
          child: OutlinedButton.icon(
            onPressed: () => _pickDate(options['today'] as String),
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text(formatDate(context, _date!)),
          ),
        ),
      ],
      TextField(
        controller: _note,
        inputFormatters: [LengthLimitingTextInputFormatter(100)],
        decoration: InputDecoration(labelText: t.noteLabel),
      ),
      FilledButton(
        onPressed: _busy || !online || _rupiah == 0 ? null : () => _checkAmount(review),
        child: Text(_busy ? t.loading : t.next),
      ),
    ];
  }
}

/// How often a scheduled transfer runs.
String repeatName(L10n t, String repeat) => switch (repeat) {
  'once' => t.repeatOnce,
  'weekly' => t.repeatWeekly,
  _ => t.repeatMonthly,
};

class _RecipientCard extends StatelessWidget {
  const _RecipientCard(this.recipient);

  final _Recipient recipient;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            recipient.name,
            style: context.text.titleMedium,
            // Chinese line breaking would split a Latin name in the middle of a word.
            locale: const Locale('id'),
          ),
          Text(
            '${recipient.bankName ?? L10n.of(context).appName}  ${recipient.number}',
            style: context.text.bodySmall!.money.copyWith(color: context.colors.mutedText),
          ),
        ],
      ),
    ),
  );
}
