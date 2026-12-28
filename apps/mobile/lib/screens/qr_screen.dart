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
import '../widgets/amount_field.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/qr_code.dart';
import '../widgets/scanner.dart';
import '../widgets/screen.dart';
import 'transfer_screen.dart';

/// Pay with a code, or show your own.
class QrScreen extends ConsumerStatefulWidget {
  const QrScreen({super.key});

  @override
  ConsumerState<QrScreen> createState() => _QrScreenState();
}

class _QrScreenState extends ConsumerState<QrScreen> {
  final _typed = TextEditingController();
  int? _account;

  /// The amount inside the code. Null: the payer decides.
  int? _amount;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _copy(String text) async {
    final messenger = ScaffoldMessenger.of(context);
    final copied = L10n.of(context).qrCopied;
    await Clipboard.setData(ClipboardData(text: text));
    messenger.showSnackBar(SnackBar(content: Text(copied)));
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return ScreenBody(
      title: t.navQr,
      children: [
        FilledButton.icon(
          onPressed: online ? () => context.push('/scan') : null,
          icon: const Icon(Icons.qr_code_scanner),
          label: Text(t.qrPay),
        ),
        const SizedBox(height: 28),
        AsyncBody(
          value: ref.watch(homeProvider),
          onRetry: () => ref.invalidate(homeProvider),
          builder: (home) {
            final account =
                home.accounts.where((a) => a.id == _account).firstOrNull ??
                home.accounts.firstOrNull;
            if (account == null) return const SizedBox.shrink();
            final code = (account: account.id, amount: _amount);
            return Section(
              title: t.qrMine,
              child: Columns(gap: 28, [
                AsyncBody(
                  value: ref.watch(qrProvider(code)),
                  onRetry: () => ref.invalidate(qrProvider(code)),
                  builder: (data) => Panel(
                    child: Column(
                      spacing: 8,
                      children: [
                        QrCodeView(
                          data['text'] as String,
                          label: t.qrImage(data['number'] as String),
                        ),
                        Text(
                          data['name'] as String,
                          textAlign: TextAlign.center,
                          style: context.text.titleMedium,
                        ),
                        if (data['amount'] case final int amount)
                          Text(formatRupiah(amount), style: context.text.titleLarge!.money),
                        Text(
                          data['text'] as String,
                          textAlign: TextAlign.center,
                          style: context.text.bodySmall!.money.copyWith(
                            color: context.colors.mutedText,
                          ),
                        ),
                        // For a device without a camera.
                        TextButton.icon(
                          onPressed: () => _copy(data['text'] as String),
                          icon: const Icon(Icons.copy),
                          label: Text(t.qrCopy),
                        ),
                      ],
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [
                    Text(t.qrMineBody, style: context.text.bodyMedium),
                    if (home.accounts.length > 1)
                      AccountChoices(
                        accounts: home.accounts,
                        value: account.id,
                        title: t.toAccount,
                        onChanged: (id) => setState(() => _account = id),
                      ),
                    AmountField(
                      controller: _typed,
                      label: t.qrAmount,
                      onChanged: () => setState(() {}),
                    ),
                    OutlinedButton(
                      onPressed: online && rupiahOf(_typed) != (_amount ?? 0)
                          ? () => setState(
                              () => _amount = rupiahOf(_typed) == 0 ? null : rupiahOf(_typed),
                            )
                          : null,
                      child: Text(t.qrApply),
                    ),
                    Text(
                      t.qrNotReal,
                      style: context.text.bodySmall!.copyWith(color: context.colors.mutedText),
                    ),
                  ],
                ),
              ]),
            );
          },
        ),
      ],
    );
  }
}

/// Reads a code with the camera, or typed. The server says who it belongs to.
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  final _text = TextEditingController();
  bool _busy = false;
  Json? _refusal;

  /// The camera sees the same code many times a second.
  String? _last;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _seen(String text) {
    if (_busy || text == _last) return;
    _last = text;
    _read(text);
  }

  Future<void> _read(String text) async {
    setState(() {
      _busy = true;
      _refusal = null;
    });
    Json reply;
    try {
      reply = await ref.read(bankProvider).call('read_qr', {'p_text': text});
    } on ApiException catch (error) {
      reply = {'code': error.problem.name};
      // The same code may be tried again.
      _last = null;
    }
    if (!mounted) return;
    if (reply['code'] == 'ok') {
      final ScannedRecipient scanned = (
        name: reply['name'] as String,
        number: reply['number'] as String,
        amount: reply['amount'] as int?,
      );
      return context.pushReplacement('/transfer', extra: scanned);
    }
    setState(() {
      _busy = false;
      _refusal = reply;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return FlowPage(
      title: t.qrScanTitle,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 20,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(BankSize.radius),
              child: SizedBox(height: 280, child: ref.watch(scannerProvider)(_seen)),
            ),
            Semantics(
              container: true,
              child: TextField(
                controller: _text,
                inputFormatters: [LengthLimitingTextInputFormatter(60)],
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: t.qrType,
                  errorText: _refusal == null ? null : replyMessage(context, _refusal!),
                ),
                onChanged: (_) => setState(() => _refusal = null),
              ),
            ),
            FilledButton(
              onPressed: _busy || !online || _text.text.trim().isEmpty
                  ? null
                  : () => _read(_text.text),
              child: Text(_busy ? t.loading : t.check),
            ),
          ],
        ),
      ],
    );
  }
}
