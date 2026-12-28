import 'dart:async';
import 'dart:io';

import 'package:bank_imbang/l10n/l10n.dart';
import 'package:bank_imbang/statement.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

import 'fake_bank.dart';
import 'helpers.dart';

class _FakeShare extends SharePlatform {
  final shared = <ShareParams>[];

  /// A share window that stays open.
  Completer<void>? open;

  @override
  Future<ShareResult> share(ShareParams params) async {
    shared.add(params);
    await open?.future;
    return const ShareResult('', ShareResultStatus.success);
  }
}

/// How often something is named in the PDF. Its structure is plain text.
int _count(List<int> pdf, String what) => RegExp(what).allMatches(String.fromCharCodes(pdf)).length;

void main() {
  setUpAll(() async {
    await loadFonts();
    await initializeDateFormatting();
  });

  // Set this to a folder to look at the files.
  final folder = Platform.environment['STATEMENT_FOLDER'];

  for (final language in ['id', 'en', 'zh']) {
    test('a statement in "$language" has every page and only the fonts it needs', () async {
      final t = lookupL10n(Locale(language));
      final long = await statementPdf(
        t,
        t.productSavings,
        FakeBank.statement(entries: 60, chinese: language == 'zh'),
      );
      final empty = await statementPdf(t, t.productSavings, FakeBank.statement(entries: 0));
      if (folder != null) {
        File('$folder/statement-$language.pdf').writeAsBytesSync(long);
        File('$folder/empty-$language.pdf').writeAsBytesSync(empty);
      }
      expect(String.fromCharCodes(long.take(5)), '%PDF-');
      expect(_count(long, r'/Type\s*/Page\b'), greaterThan(1));
      expect(_count(empty, r'/Type\s*/Page\b'), 1);
      expect(_count(long, 'NotoSansSC') > 0, language == 'zh');
      // The Chinese font has two megabytes. Only the characters in use are embedded.
      expect(long.length, lessThan(250000));
    });
  }

  test('a note in Chinese is readable in every language', () async {
    final t = lookupL10n(const Locale('id'));
    final pdf = await statementPdf(t, t.productSavings, FakeBank.statement(entries: 3));
    expect(_count(pdf, 'NotoSansSC'), greaterThan(0));
  });

  testWidgets('a month is shared as a PDF, and one that is not ready says so', (tester) async {
    final share = _FakeShare()..open = Completer();
    SharePlatform.instance = share;
    await pumpBank(tester, saved: {'locale': 'en'}, location: '/account/1');
    await tester.scrollUntilVisible(find.text('December 2025'), 200);
    await tester.runAsync(() async {
      await tester.tap(find.text('December 2025'));
      for (var i = 0; i < 100 && share.shared.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    // Settles while the share window is still open, so nothing turns or waits.
    await tester.pumpAndSettle();
    expect(share.shared.single.fileNameOverrides, ['bank-imbang-1084880218-2025-12.pdf']);
    expect(share.shared.single.files!.single.mimeType, 'application/pdf');
    await tester.scrollUntilVisible(find.text('November 2025'), 200);
    await tester.tap(find.text('November 2025'));
    await tester.pumpAndSettle();
    expect(find.text("This month's statement is not ready yet."), findsOneWidget);
    expect(share.shared, hasLength(1));
  });
}
