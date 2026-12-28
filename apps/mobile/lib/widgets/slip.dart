import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../money.dart';
import '../theme/theme.dart';
import 'layout.dart';
import 'status_label.dart';

typedef SlipParty = ({String name, String bank, String account});

/// Everything here comes from the server. The slip never adds or subtracts.
typedef SlipData = ({
  SlipParty from,
  SlipParty to,
  int amount,

  /// Null for what has no fee of its own, such as interest.
  int? fee,

  /// Set when the fee is taken from what arrives: a penalty.
  String? deducted,
  int? tax,

  /// What an installment consists of.
  List<(String, String)> parts,
  int total,
  String time,

  /// The bank's date, when it is not the day on the clock.
  String? businessDate,
  String? reference,
  String note,
  String noteLabel,
  String? expires,

  /// How it was sent or paid. Null for a plain transfer here.
  String? method,
  TransferStatus status,
});

/// The customer slip: from on one side, to on the other, amount across the
/// middle. This is the receipt.
class Slip extends StatelessWidget {
  const Slip(this.data, {super.key});

  final SlipData data;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final c = context.colors;
    final line = Container(width: 2, color: c.primary);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(BankSize.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Center(child: StatusLabel(data.status)),
          ),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _Side(label: t.slipFrom, party: data.from, alignment: TextAlign.end),
                ),
                line,
                Expanded(
                  child: _Side(label: t.slipTo, party: data.to, alignment: TextAlign.start),
                ),
              ],
            ),
          ),
          Container(
            color: c.primarySubtle,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatRupiah(data.amount),
                style: context.text.displayLarge!.money.copyWith(color: c.primary),
              ),
            ),
          ),
          Center(child: SizedBox(height: 16, child: line)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              children: [
                if (data.method case final method?) DetailRow(t.slipMethod, method),
                if (data.fee case final fee?)
                  if (data.deducted case final label?)
                    DetailRow(label, '-${formatRupiah(fee)}')
                  else
                    DetailRow(t.slipFee, fee == 0 ? t.free : formatRupiah(fee)),
                if (data.tax case final tax? when tax > 0)
                  DetailRow(t.slipTax, '-${formatRupiah(tax)}'),
                for (final (label, value) in data.parts) DetailRow(label, value),
                DetailRow(t.slipTotal, formatRupiah(data.total), strong: true),
                DetailRow(t.slipTime, data.time),
                if (data.businessDate case final date?) DetailRow(t.slipBusinessDate, date),
                if (data.expires case final expires?) DetailRow(t.slipExpires, expires),
                if (data.reference case final reference?) DetailRow(t.slipReference, reference),
                if (data.note.isNotEmpty) DetailRow(data.noteLabel, data.note),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({required this.label, required this.party, required this.alignment});

  final String label;
  final SlipParty party;
  final TextAlign alignment;

  @override
  Widget build(BuildContext context) {
    final muted = context.text.bodySmall!.copyWith(color: context.colors.mutedText);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, textAlign: alignment, style: muted),
            Text(
              party.name,
              textAlign: alignment,
              style: context.text.titleMedium,
              // Chinese line breaking would split a Latin name in the middle of a word.
              locale: const Locale('id'),
            ),
            Text(party.bank, textAlign: alignment, style: muted),
            Text(party.account, textAlign: alignment, style: muted.money),
          ],
        ),
      ),
    );
  }
}
