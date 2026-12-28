import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../money.dart';
import '../theme/theme.dart';
import '../widgets/balance.dart';
import '../widgets/layout.dart';
import '../widgets/movement.dart';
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
      deducted: null,
      tax: null,
      parts: [],
      businessDate: null,
      total: 50000000,
      time: '15/01/2026 10:42 WIB',
      reference: null,
      note: '',
      noteLabel: '',
      expires: '15/01/2026 12:42 WIB',
      method: null,
      status: TransferStatus.held,
    );
    const SlipData completed = (
      from: _budi,
      to: _long,
      amount: 1000000,
      fee: 2500,
      deducted: null,
      tax: null,
      parts: [],
      businessDate: null,
      total: 1002500,
      time: '15/01/2026 11:08 WIB',
      reference: 'TRF-20260115-000517',
      note: 'Uang kos',
      noteLabel: 'Catatan',
      expires: null,
      method: null,
      status: TransferStatus.completed,
    );
    return ScreenBody(
      title: t.previewTitle,
      children: [
        Text(t.previewIntro, style: context.text.bodyMedium),
        _Section(t.previewSlip, const Columns([Slip(held), Slip(completed)])),
        _Section(
          t.previewBalance,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Balance(125750000),
              const SizedBox(height: 12),
              Movement(title: t.transferTo('Sari Wijaya'), amount: 50000000, incoming: false),
              const Divider(),
              Movement(title: t.transferFrom('Sari Wijaya'), amount: 750000, incoming: true),
            ],
          ),
        ),
        _Section(
          t.previewButtons,
          Columns([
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
          Columns([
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
    child: Section(title: title, child: child),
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
  Widget build(BuildContext context) => Balance(
    amount: widget.amount,
    hidden: _hidden,
    onToggle: () => setState(() => _hidden = !_hidden),
  );
}
