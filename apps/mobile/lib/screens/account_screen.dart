import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../money.dart';
import '../statement.dart';
import '../theme/theme.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/screen.dart';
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
                    const SizedBox(height: 4),
                    _Statements(account),
                  ],
                ),
        ),
      ],
    );
  }
}

/// One PDF for each month that is over.
class _Statements extends ConsumerStatefulWidget {
  const _Statements(this.account);

  final Account account;

  @override
  ConsumerState<_Statements> createState() => _StatementsState();
}

class _StatementsState extends ConsumerState<_Statements> {
  /// The month whose PDF is being made.
  String? _making;
  String? _problem;

  Future<void> _make(String month) async {
    final t = L10n.of(context);
    final product = productName(t, widget.account.product);
    final box = context.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    setState(() {
      _making = month;
      _problem = null;
    });
    String? problem;
    try {
      final reply = await ref.read(bankProvider).call('statement', {
        'p_account': widget.account.id,
        'p_month': month,
      });
      if (reply['code'] == 'ok') {
        final bytes = await statementPdf(t, product, reply);
        final name = 'bank-imbang-${widget.account.number}-${month.substring(0, 7)}.pdf';
        // The PDF is ready. The share window can stay open for as long as it likes.
        if (mounted) setState(() => _making = null);
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile.fromData(bytes, mimeType: 'application/pdf', name: name)],
            fileNameOverrides: [name],
            sharePositionOrigin: origin,
          ),
        );
      } else if (mounted) {
        problem = replyMessage(context, reply);
      }
    } on ApiException catch (error) {
      if (mounted) problem = replyMessage(context, {'code': error.problem.name});
    } on Object catch (error) {
      debugPrint('statement: $error');
      problem = t.statementFailed;
    }
    // Another month may have started while the share window was open.
    if (!mounted || (_making != null && _making != month)) return;
    setState(() {
      _making = null;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    final provider = statementMonthsProvider(widget.account.id);
    return Section(
      title: t.statements,
      child: AsyncBody(
        value: ref.watch(provider),
        onRetry: () => ref.invalidate(provider),
        rows: 2,
        builder: (months) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (months.isEmpty)
              StateMessage(kind: .empty, title: t.statementsNone, body: t.statementsBody)
            else ...[
              Text(t.statementsBody, style: context.text.bodyMedium),
              RowList([
                for (final month in months)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: Text(formatMonth(context, month), style: context.text.bodyLarge),
                    trailing: _making == month
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            Icons.picture_as_pdf_outlined,
                            color: context.colors.primary,
                            semanticLabel: t.statementMake(formatMonth(context, month)),
                          ),
                    onTap: online && _making == null ? () => _make(month) : null,
                  ),
              ]),
            ],
            if (_problem case final problem?) ErrorText(problem),
          ],
        ),
      ),
    );
  }
}
