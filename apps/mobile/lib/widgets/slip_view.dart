import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../money.dart';
import '../theme/theme.dart';
import 'brand.dart';
import 'slip.dart';
import 'status_label.dart';

/// Turns the server's slip into what the [Slip] shows.
SlipData slipData(BuildContext context, Json json) {
  final t = L10n.of(context);
  final at = DateTime.parse(json['at'] as String);
  final day = json['date'] as String?;
  // The bank itself is on the other side, not its cash.
  final fromBank = const {
    'interest',
    'account_fee',
    'loan_payout',
    'loan_payment',
  }.contains(json['kind']);
  final loan = json['loan'] as Json?;
  final penalty = json['kind'] == 'deposit_out';
  SlipParty party(String side) {
    final data = json[side] as Json? ?? const {};
    return (
      name: data['name'] as String? ?? (fromBank ? t.appName : t.bankCash),
      bank: data['bank'] as String? ?? t.appName,
      account: data['number'] as String? ?? '',
    );
  }

  return (
    from: party('from'),
    to: party('to'),
    amount: json['amount'] as int,
    fee: fromBank || (penalty && json['fee'] == 0) ? null : json['fee'] as int,
    deducted: penalty ? t.depositPenalty : null,
    tax: json['tax'] as int?,
    parts: [
      if (loan != null) ...[
        if (loan['kind'] != 'payoff')
          (t.loan, t.loanPaidCount(loan['number'] as int, loan['months'] as int)),
        (t.loanPrincipal, formatRupiah(loan['principal'] as int)),
        (t.loanInterest, formatRupiah(loan['interest'] as int)),
        if (loan['lateFee'] as int > 0) (t.loanLateFee, formatRupiah(loan['lateFee'] as int)),
      ],
    ],
    total: json['total'] as int,
    time: formatDateTime(context, at),
    businessDate: day != null && isOtherDay(day, at) ? formatDate(context, day) : null,
    reference: json['reference'] as String?,
    note: json['note'] as String,
    // A bill's note is the customer's number at the company.
    noteLabel: json['transferKind'] == 'bill' ? t.billNumber : t.slipNote,
    expires: switch (json['expiresAt']) {
      final String at => formatDateTime(context, DateTime.parse(at)),
      _ => null,
    },
    method: switch (json['transferKind']) {
      final String kind when const {'instant', 'clearing', 'high_value'}.contains(kind) =>
        methodName(t, kind),
      'card' => t.cardUsedFor,
      _ => null,
    },
    status: TransferStatus.values.byName(json['status'] as String),
  );
}

/// A slip that can be shared as an image. The image says "SIMULASI" too.
class SlipView extends StatefulWidget {
  const SlipView(this.slip, {super.key});

  final Json slip;

  @override
  State<SlipView> createState() => _SlipViewState();
}

class _SlipViewState extends State<SlipView> {
  final _image = GlobalKey();
  bool _sharing = false;

  Future<void> _share() async {
    final t = L10n.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final background = context.colors.background;
    final button = context.findRenderObject()! as RenderBox;
    setState(() => _sharing = true);
    try {
      final boundary = _image.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final bytes = await _withMargin(await boundary.toImage(pixelRatio: _scale), background);
      final name = 'bank-imbang-${widget.slip['reference'] ?? widget.slip['id']}.png';
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes.buffer.asUint8List(), mimeType: 'image/png', name: name)],
          fileNameOverrides: [name],
          sharePositionOrigin: button.localToGlobal(Offset.zero) & button.size,
        ),
      );
    } on Object catch (error) {
      debugPrint('share: $error');
      messenger.showSnackBar(SnackBar(content: Text(t.shareFailed)));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  static const _scale = 3.0;

  /// The slip fills the screen's width, but a picture needs space around it.
  static Future<ByteData> _withMargin(ui.Image slip, Color background) async {
    const margin = 16 * _scale;
    final width = slip.width + margin * 2;
    final height = slip.height + margin * 2;
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..drawColor(background, BlendMode.src)
      ..drawImage(slip, const Offset(margin, margin), Paint());
    final picture = recorder.endRecording();
    final image = await picture.toImage(width.round(), height.round());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    slip.dispose();
    picture.dispose();
    image.dispose();
    return bytes!;
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      RepaintBoundary(
        key: _image,
        child: ColoredBox(
          color: context.colors.background,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                spacing: 8,
                children: [
                  const BrandMark(),
                  Expanded(child: Text(L10n.of(context).appName, style: context.text.titleMedium)),
                  const SimulationLabel(),
                ],
              ),
              Slip(slipData(context, widget.slip)),
            ],
          ),
        ),
      ),
      OutlinedButton.icon(
        onPressed: _sharing ? null : _share,
        icon: const Icon(Icons.share_outlined),
        label: Text(L10n.of(context).share),
      ),
    ],
  );
}
