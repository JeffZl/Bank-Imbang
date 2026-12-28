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
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/pin_pad.dart';
import '../widgets/slip_view.dart';
import '../widgets/states.dart';
import 'home_screen.dart';

final _optionsProvider = FutureProvider.autoDispose<Json>((ref) async {
  await readySandbox(ref);
  final reply = await ref.read(bankProvider).call('transfer_options');
  if (reply['code'] != 'ok') throw const ApiException(.failed);
  return reply;
});

typedef _Recipient = ({String name, String number});

enum _Step { recipient, amount, review, pin }

/// Recipient, amount, review, PIN, result. One main action at a time.
class TransferScreen extends ConsumerStatefulWidget {
  const TransferScreen({super.key});

  @override
  ConsumerState<TransferScreen> createState() => _TransferScreenState();
}

class _TransferScreenState extends ConsumerState<TransferScreen> {
  final _number = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();

  _Step _step = .recipient;
  bool _busy = false;

  /// Why the current step was refused.
  Json? _refusal;
  _Recipient? _recipient;
  int? _from;

  /// The server's answer for the review screen: fee, total, arrival.
  Json? _review;

  /// Made once per reviewed transfer, and kept when the PIN was wrong.
  String? _key;

  @override
  void dispose() {
    _number.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  int get _rupiah => int.tryParse(_amount.text.replaceAll('.', '')) ?? 0;

  void _go(_Step step) => setState(() {
    _step = step;
    _refusal = null;
  });

  void _back() => switch (_step) {
    .recipient => leaveFlow(context),
    .amount => _go(.recipient),
    .review => _go(.amount),
    .pin => _go(.review),
  };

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
    if (accounts.length == 1 && (accounts.single as Json)['number'] == _number.text) {
      setState(() => _refusal = const {'code': 'same_account'});
      return;
    }
    _ask('find_recipient', {'p_number': _number.text}, (reply) {
      _recipient = (name: reply['name'] as String, number: reply['number'] as String);
      _step = .amount;
    });
  }

  void _checkAmount() => _ask(
    'review_transfer',
    {'p_from': _from, 'p_to_number': _recipient!.number, 'p_amount': _rupiah},
    (reply) {
      _review = reply;
      _key = newTransferKey();
      _step = .review;
    },
  );

  Future<void> _send(String pin) async {
    final reply = await ref
        .read(transferProvider.notifier)
        .send(
          PendingTransfer(
            key: _key!,
            from: _from!,
            number: _recipient!.number,
            name: _recipient!.name,
            amount: _rupiah,
            note: _note.text.trim(),
          ),
          pin,
        );
    // Only these come back to the PIN. Every other answer has its own view.
    const again = {'wrong_pin', 'pin_locked', 'failed'};
    if (mounted) setState(() => _refusal = again.contains(reply['code']) ? reply : null);
  }

  void _finish() {
    ref.read(transferProvider.notifier).dismiss();
    context.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final transfer = ref.watch(transferProvider);
    final state = transfer.value;
    if (state == null) {
      return FlowPage(
        title: t.transfer,
        children: [
          AsyncBody(
            value: transfer,
            onRetry: () => ref.invalidate(transferProvider),
            builder: (_) => const SizedBox.shrink(),
          ),
        ],
      );
    }

    if (state.sending) {
      return PopScope(
        canPop: false,
        child: FlowPage(title: t.transfer, canGoBack: false, children: [_Sending(state.pending!)]),
      );
    }
    if (state.pending case final pending?) {
      // Leaving is fine: the home screen keeps showing it.
      return FlowPage(title: t.transfer, children: [_Unknown(pending)]);
    }
    if ((state.transfer, state.result) case (final sent?, final result?)) {
      return PopScope(
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) ref.read(transferProvider.notifier).dismiss();
        },
        child: FlowPage(
          title: t.transfer,
          onBack: _finish,
          children: [_Result(sent, result, onDone: _finish)],
        ),
      );
    }

    final options = ref.watch(_optionsProvider);
    return PopScope(
      canPop: _step == .recipient,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: FlowPage(
        title: t.transfer,
        onBack: _back,
        children: [
          AsyncBody(
            value: options,
            onRetry: () => ref.invalidate(_optionsProvider),
            rows: 5,
            builder: (options) => _buildStep(t, options),
          ),
        ],
      ),
    );
  }

  Widget _buildStep(L10n t, Json options) {
    final online = ref.watch(onlineProvider);
    final accounts = [for (final a in options['accounts'] as List) Account.fromJson(a as Json)];
    _from ??= accounts.firstOrNull?.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        Semantics(
          header: true,
          child: Text(switch (_step) {
            .recipient => t.recipientTitle,
            .amount => t.amountTitle,
            .review => t.reviewTitle,
            .pin => t.pinTitle,
          }, style: context.text.titleLarge),
        ),
        ...switch (_step) {
          .recipient => _recipientStep(t, options, online),
          .amount => _amountStep(t, options, accounts, online),
          .review => _reviewStep(t, online),
          .pin => _pinStep(t, online),
        },
      ],
    );
  }

  String? get _message => _refusal == null ? null : replyMessage(context, _refusal!);

  List<Widget> _recipientStep(L10n t, Json options, bool online) {
    final recipients = [for (final r in options['recipients'] as List) r as Json];
    return [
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
                          recipient['number'] as String,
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
                        onTap: () => setState(() {
                          _recipient = (
                            name: recipient['name'] as String,
                            number: recipient['number'] as String,
                          );
                          _step = .amount;
                          _refusal = null;
                        }),
                      ),
                    ],
                  ],
                ),
              ),
      ),
    ];
  }

  List<Widget> _amountStep(L10n t, Json options, List<Account> accounts, bool online) {
    final from = accounts.where((a) => a.id == _from).firstOrNull;
    return [
      _RecipientCard(_recipient!),
      if (accounts.length > 1)
        Choices<int?>(
          title: t.fromAccount,
          value: _from,
          options: {
            for (final a in accounts)
              a.id: '${productName(t, a.product)} ${a.number}\n${formatRupiah(a.available)}',
          },
          onChanged: (id) => setState(() {
            _from = id;
            _refusal = null;
          }),
        ),
      TextField(
        controller: _amount,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [_RupiahFormatter()],
        style: context.text.titleLarge!.money,
        decoration: InputDecoration(
          labelText: t.amountLabel,
          prefixText: 'Rp',
          errorText: _message,
          helperText: [
            if (from != null) '${t.availableBalance} ${formatRupiah(from.available)}',
            t.dailyLeft(formatRupiah(options['dailyLeft'] as int)),
          ].join('\n'),
        ),
        onChanged: (_) => setState(() => _refusal = null),
      ),
      TextField(
        controller: _note,
        inputFormatters: [LengthLimitingTextInputFormatter(100)],
        decoration: InputDecoration(labelText: t.noteLabel),
      ),
      FilledButton(
        onPressed: _busy || !online || _rupiah == 0 ? null : _checkAmount,
        child: Text(_busy ? t.loading : t.next),
      ),
    ];
  }

  List<Widget> _reviewStep(L10n t, bool online) {
    final review = _review!;
    final needsReview = review['review'] as bool;
    final fee = review['fee'] as int;
    return [
      Panel(
        child: Column(
          children: [
            DetailRow(t.recipient, _recipient!.name, strong: true),
            DetailRow(t.accountNumber, _recipient!.number),
            DetailRow(t.bank, t.appName),
            const Divider(height: 16),
            DetailRow(t.amountLabel, formatRupiah(_rupiah)),
            DetailRow(t.slipFee, fee == 0 ? t.free : formatRupiah(fee)),
            DetailRow(t.slipTotal, formatRupiah(review['total'] as int), strong: true),
            DetailRow(t.arrival, needsReview ? t.arrivalReview : t.arrivalNow),
            if (_note.text.trim().isNotEmpty) DetailRow(t.slipNote, _note.text.trim()),
          ],
        ),
      ),
      if (needsReview) StateMessage(kind: .waiting, title: t.arrivalReview, body: t.reviewNotice),
      FilledButton(
        onPressed: online ? () => _go(.pin) : null,
        child: Text(t.sendAmount(formatRupiah(_rupiah))),
      ),
    ];
  }

  List<Widget> _pinStep(L10n t, bool online) => [
    Text(t.pinPrompt(formatRupiah(_rupiah), _recipient!.name), style: context.text.bodyLarge),
    PinPad(onDone: _send, enabled: online, message: online ? _message : t.needConnection),
  ];
}

/// Dots while typing: 1250000 becomes 1.250.000.
class _RupiahFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp('[^0-9]'), '');
    // Twelve digits is far above any limit and still an exact number.
    if (digits.length > 12) return oldValue;
    final amount = int.tryParse(digits);
    final text = amount == null || amount == 0 ? '' : formatRupiah(amount).substring(2);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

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
            '${L10n.of(context).appName}  ${recipient.number}',
            style: context.text.bodySmall!.money.copyWith(color: context.colors.mutedText),
          ),
        ],
      ),
    ),
  );
}

class _Sending extends StatelessWidget {
  const _Sending(this.transfer);

  final PendingTransfer transfer;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Column(
      spacing: 20,
      children: [
        const SizedBox(height: 40),
        const CircularProgressIndicator(),
        Text(
          L10n.of(context).sendingAmount(formatRupiah(transfer.amount)),
          textAlign: TextAlign.center,
          style: context.text.titleMedium,
        ),
      ],
    ),
  );
}

/// No answer came. Says so, checks by itself, and never offers to send again.
class _Unknown extends ConsumerWidget {
  const _Unknown(this.transfer);

  final PendingTransfer transfer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    return StateMessage(
      kind: .waiting,
      title: t.unknownTitle,
      body: t.unknownBody(formatRupiah(transfer.amount), transfer.name),
      action: OutlinedButton(
        onPressed: ref.read(transferProvider.notifier).settle,
        child: Text(t.checkNow),
      ),
    );
  }
}

class _Result extends ConsumerWidget {
  const _Result(this.transfer, this.result, {required this.onDone});

  final PendingTransfer transfer;
  final Json result;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    var slip = result['slip'] as Json?;
    // The decision may arrive while this screen is still open.
    if (result['code'] == 'held' && slip != null) {
      slip = ref.watch(slipProvider(slip['id'] as String)).value ?? slip;
    }
    final done = FilledButton(onPressed: onDone, child: Text(t.done));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: switch (result['code']) {
        'ok' || 'held' => [
          Semantics(
            header: true,
            liveRegion: true,
            child: Text(switch (slip?['status']) {
              'rejected' => t.rejectedTitle,
              'expired' => t.expiredTitle,
              'returned' => t.returnedTitle,
              'held' => t.heldTitle,
              _ => result['code'] == 'ok' || slip != null ? t.doneTitle : t.heldTitle,
            }, style: context.text.titleLarge),
          ),
          if (const {'rejected', 'expired', 'returned'}.contains(slip?['status']))
            Text(t.moneyBack, style: context.text.bodyMedium)
          else if (slip?['expiresAt'] case final String until)
            Text(
              t.heldBody(formatDateTime(context, DateTime.parse(until))),
              style: context.text.bodyMedium,
            ),
          if (slip != null) SlipView(slip),
          done,
        ],
        'not_sent' => [
          StateMessage(
            kind: .error,
            title: t.notSentTitle,
            body: t.notSentBody(formatRupiah(transfer.amount), transfer.name),
          ),
          done,
        ],
        _ => [
          StateMessage(
            kind: .error,
            title: t.errorTitle,
            body: '${replyMessage(context, result)} ${t.errorBody}',
          ),
          done,
        ],
      },
    );
  }
}
