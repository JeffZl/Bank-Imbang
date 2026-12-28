import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'api.dart';
import 'l10n/l10n.dart';
import 'money.dart';
import 'theme/tokens.g.dart';
import 'widgets/movement.dart';

/// One month of one account as a PDF. Every amount comes from the server,
/// including the balance after each line.
///
/// On paper there is no dark mode, so this always uses the light colors.
Future<Uint8List> statementPdf(L10n t, String productName, Json data) async {
  const c = BankColors.light;
  final locale = t.localeName;
  final day = DateFormat.MMMd(locale);
  final date = DateFormat.yMMMd(locale);
  final month = DateFormat.yMMMM(locale).format(DateTime.parse(data['month'] as String));
  final entries = (data['entries'] as List).cast<Json>();

  Future<pw.Font> font(String name) async =>
      pw.Font.ttf(await rootBundle.load('assets/fonts/$name.ttf'));
  // Two megabytes, so only when something here is written in Chinese.
  final chinese = locale == 'zh' || _chinese.hasMatch(jsonEncode(data))
      ? await font('NotoSansSC_400Regular')
      : null;
  final base = pw.TextStyle(
    font: await font('PublicSansTabular_400Regular'),
    fontBold: await font('PublicSansTabular_600SemiBold'),
    fontFallback: [?chinese],
    fontSize: 9,
    lineSpacing: 2,
    color: _pdf(c.text),
  );
  final muted = base.copyWith(color: _pdf(c.mutedText), fontSize: 8);
  final strong = base.copyWith(fontWeight: pw.FontWeight.bold);

  pw.Widget amount(String text, [pw.TextStyle? style]) =>
      pw.Text(text, style: style ?? base, textAlign: pw.TextAlign.right, softWrap: false);
  pw.Widget cell(pw.Widget child) =>
      pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5), child: child);
  pw.TableRow line(List<pw.Widget> cells, {PdfColor? background, bool repeat = false}) =>
      pw.TableRow(
        repeat: repeat,
        verticalAlignment: pw.TableCellVerticalAlignment.top,
        decoration: pw.BoxDecoration(
          color: background,
          border: pw.Border(bottom: pw.BorderSide(color: _pdf(c.border), width: 0.5)),
        ),
        children: [for (final child in cells) cell(child)],
      );
  // Without the "Rp", which the heading of the table says once.
  String digits(Object? value) => formatRupiah(value! as int).replaceFirst('Rp', '');

  String signed(String sign, Object? value) =>
      value == 0 ? formatRupiah(0) : '$sign${formatRupiah(value! as int)}';

  final document = pw.Document(
    title: '${t.statement} $month',
    author: '${t.appName} (${t.simulation})',
    creator: t.appName,
  );
  document.addPage(
    pw.MultiPage(
      maxPages: 200,
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(40, 36, 40, 32),
        theme: pw.ThemeData(defaultTextStyle: base),
      ),
      header: (_) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 20),
        child: pw.Row(
          children: [
            _mark(_pdf(c.primary)),
            pw.SizedBox(width: 8),
            pw.Text(t.appName, style: strong.copyWith(fontSize: 14)),
            pw.SizedBox(width: 10),
            // On every page, like on every screen.
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: _pdf(c.waiting)),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Text(t.simulation, style: strong.copyWith(color: _pdf(c.waiting))),
            ),
            pw.Spacer(),
            pw.Text(month, style: strong.copyWith(fontSize: 11)),
          ],
        ),
      ),
      footer: (context) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 12),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(child: _sentence(t.statementNotice, muted)),
            pw.SizedBox(width: 24),
            pw.Text(t.statementPage(context.pageNumber, context.pagesCount), style: muted),
          ],
        ),
      ),
      build: (_) => [
        pw.Text(t.statement, style: strong.copyWith(fontSize: 18)),
        pw.SizedBox(height: 14),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: _facts(muted, base, [
                (t.statementHolder, data['name'] as String),
                (t.accountNumber, data['number'] as String),
                (t.statementProduct, productName),
                (
                  t.statementPeriod,
                  '${date.format(DateTime.parse(data['from'] as String))} - '
                      '${date.format(DateTime.parse(data['to'] as String))}',
                ),
              ]),
            ),
            pw.SizedBox(width: 24),
            pw.Expanded(
              child: _facts(muted, base, atEnd: true, [
                (t.statementOpening, formatRupiah(data['opening'] as int)),
                ('${t.moneyIn} (${data['countIn']})', signed('+', data['moneyIn'])),
                ('${t.moneyOut} (${data['countOut']})', signed('-', data['moneyOut'])),
                (t.statementClosing, formatRupiah(data['closing'] as int)),
              ]),
            ),
          ],
        ),
        pw.SizedBox(height: 18),
        pw.Table(
          columnWidths: const {
            0: pw.FixedColumnWidth(62),
            1: pw.FlexColumnWidth(),
            2: pw.FixedColumnWidth(88),
            3: pw.FixedColumnWidth(88),
            4: pw.FixedColumnWidth(96),
          },
          children: [
            line(repeat: true, background: _pdf(c.primarySubtle), [
              pw.Text(t.statementDate, style: strong),
              pw.Text(t.statementDetails, style: strong),
              amount('${t.moneyIn} (Rp)', strong),
              amount('${t.moneyOut} (Rp)', strong),
              amount('${t.statementBalance} (Rp)', strong),
            ]),
            line([
              pw.Text(day.format(DateTime.parse(data['from'] as String))),
              pw.Text(t.statementOpening),
              pw.SizedBox(),
              pw.SizedBox(),
              amount(digits(data['opening'])),
            ]),
            for (final entry in entries)
              line([
                pw.Text(day.format(DateTime.parse(entry['date'] as String))),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      movementTitle(
                        t,
                        entry['kind'] as String,
                        entry['party'] as String?,
                        incoming: entry['direction'] == 'in',
                      ),
                    ),
                    if ((entry['note'] as String).isNotEmpty)
                      _sentence(entry['note'] as String, muted),
                    pw.Text(entry['reference'] as String, style: muted),
                  ],
                ),
                amount(entry['direction'] == 'in' ? digits(entry['amount']) : ''),
                amount(entry['direction'] == 'in' ? '' : digits(entry['amount'])),
                amount(digits(entry['balance'])),
              ]),
            line(background: _pdf(c.primarySubtle), [
              pw.Text(day.format(DateTime.parse(data['to'] as String)), style: strong),
              pw.Text(entries.isEmpty ? t.statementNone : t.statementClosing, style: strong),
              amount(digits(data['moneyIn']), strong),
              amount(digits(data['moneyOut']), strong),
              amount(digits(data['closing']), strong),
            ]),
          ],
        ),
      ],
    ),
  );
  return document.save();
}

final _chinese = RegExp('[\u2e80-\u9fff\uf900-\ufaff\uff00-\uffef]');

PdfColor _pdf(Color color) => PdfColor.fromInt(color.toARGB32());

/// Chinese has no spaces to break a line at, so each character stands alone.
pw.Widget _sentence(String text, pw.TextStyle style) => _chinese.hasMatch(text)
    ? pw.Wrap(
        children: [
          for (final part in RegExp(
            '[^\u2e80-\u9fff\uf900-\ufaff\uff00-\uffef]+|.',
            unicode: true,
          ).allMatches(text))
            pw.Text(part[0]!, style: style),
        ],
      )
    : pw.Text(text, style: style);

/// Labels on the left, their values beside them or at the end of the line.
pw.Widget _facts(
  pw.TextStyle label,
  pw.TextStyle value,
  List<(String, String)> rows, {
  bool atEnd = false,
}) => pw.Column(
  children: [
    for (final (name, text) in rows)
      pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 5),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(width: 84, child: pw.Text(name, style: label.copyWith(fontSize: 9))),
            pw.Expanded(
              child: pw.Text(
                text,
                style: value,
                textAlign: atEnd ? pw.TextAlign.right : pw.TextAlign.left,
              ),
            ),
          ],
        ),
      ),
  ],
);

/// The same mark as on the screens.
pw.Widget _mark(PdfColor color) => pw.CustomPaint(
  size: const PdfPoint(18, 18),
  painter: (canvas, size) {
    final unit = size.x / 24;
    canvas.setFillColor(color);
    for (final (x, y, w, h) in const [(11, 2, 2, 20), (2, 8, 7, 8), (15, 8, 7, 8)]) {
      canvas.drawRect(x * unit, y * unit, w * unit, h * unit);
    }
    canvas.fillPath();
  },
);
