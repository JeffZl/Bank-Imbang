import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../money.dart';
import '../theme/theme.dart';
import '../widgets/screen.dart';
import '../widgets/slip.dart';
import '../widgets/states.dart';
import '../widgets/status_label.dart';

const _budi = (name: 'Budi Santoso', bank: 'Bank Imbang', account: '1020 3040 56');
const _sari = (name: 'Sari Wijaya', bank: 'Bank Imbang', account: '1020 7781 09');
const _long = (
  name: 'Raden Ayu Kusumaningtyas Wulandari',
  bank: 'Bank Sungai',
  account: '8800 1204 5567 31',
);

/// Development only. Shows the design with fixed data for the owner to approve.
class PreviewScreen extends StatelessWidget {
  const PreviewScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    const SlipData held = (
      from: _budi,
      to: _sari,
      amount: 50000000,
      fee: 0,
      total: 50000000,
      time: '15/01/2026 10:42 WIB',
      reference: 'TRF-20260115-000482',
      status: TransferStatus.held,
    );
    const SlipData completed = (
      from: _budi,
      to: _long,
      amount: 1000000,
      fee: 2500,
      total: 1002500,
      time: '15/01/2026 11:08 WIB',
      reference: 'TRF-20260115-000517',
      status: TransferStatus.completed,
    );
    return ScreenBody(
      title: t.previewTitle,
      children: [
        Text(t.previewIntro, style: context.text.bodyMedium),
        _Section(t.previewSlip, const _Columns([Slip(held), Slip(completed)])),
        _Section(
          t.previewBalance,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Balance(125750000),
              const SizedBox(height: 12),
              _Movement(title: t.previewTransferTo('Sari Wijaya'), amount: 50000000, incoming: false),
              const Divider(),
              _Movement(title: t.previewTransferFrom('Sari Wijaya'), amount: 750000, incoming: true),
            ],
          ),
        ),
        _Section(
          t.previewButtons,
          _Columns([
            FilledButton(onPressed: () {}, child: Text(t.sendAmount(formatRupiah(50000000)))),
            FilledButton(onPressed: null, child: Text(t.sendingAmount(formatRupiah(50000000)))),
            OutlinedButton(onPressed: () {}, child: Text(t.share)),
            TextButton(onPressed: () {}, child: Text(t.cancel)),
          ]),
        ),
        _Section(
          t.previewStatuses,
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final status in TransferStatus.values) StatusLabel(status)],
          ),
        ),
        _Section(
          t.previewStates,
          _Columns([
            const LoadingRows(rows: 2),
            StateMessage(kind: .empty, title: t.emptyTitle, body: t.emptyBody),
            StateMessage(
              kind: .error,
              title: t.errorTitle,
              body: t.errorBody,
              action: OutlinedButton(onPressed: () {}, child: Text(t.retry)),
            ),
            StateMessage(kind: .offline, title: t.offlineTitle, body: t.offlineBody('10:42')),
          ]),
        ),
        _Section(
          t.previewType,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(t.typeBalance, style: context.text.displayLarge),
              Text(t.typeTitle, style: context.text.titleLarge),
              Text(t.typeBody, style: context.text.bodyLarge),
              Text(t.typeSmall, style: context.text.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.child);

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 32),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Semantics(header: true, child: Text(title, style: context.text.titleMedium)),
        child,
      ],
    ),
  );
}

/// One column on a phone, two from tablet width.
class _Columns extends StatelessWidget {
  const _Columns(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 16.0;
      final columns = constraints.maxWidth >= 600 ? 2 : 1;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final child in children) SizedBox(width: width, child: child)],
      );
    },
  );
}

class _Balance extends StatefulWidget {
  const _Balance(this.amount);

  final int amount;

  @override
  State<_Balance> createState() => _BalanceState();
}

class _BalanceState extends State<_Balance> {
  bool _hidden = false;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t.availableBalance,
          style: context.text.bodySmall!.copyWith(color: context.colors.mutedText),
        ),
        Row(
          spacing: 8,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _hidden ? 'Rp••••••' : formatRupiah(widget.amount),
                  semanticsLabel: _hidden ? t.balanceHidden : null,
                  style: context.text.displayLarge!.money,
                ),
              ),
            ),
            IconButton(
              tooltip: _hidden ? t.showBalance : t.hideBalance,
              onPressed: () => setState(() => _hidden = !_hidden),
              icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
            ),
          ],
        ),
      ],
    );
  }
}

/// Money in and out differ by sign and label, never by color alone.
class _Movement extends StatelessWidget {
  const _Movement({required this.title, required this.amount, required this.incoming});

  final String title;
  final int amount;
  final bool incoming;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final c = context.colors;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: context.text.bodyLarge),
                  Text(
                    incoming ? t.moneyIn : t.moneyOut,
                    style: context.text.bodySmall!.copyWith(color: c.mutedText),
                  ),
                ],
              ),
            ),
            Text(
              '${incoming ? '+' : '-'}${formatRupiah(amount)}',
              style: context.text.titleMedium!.money.copyWith(color: incoming ? c.success : c.text),
            ),
          ],
        ),
      ),
    );
  }
}
