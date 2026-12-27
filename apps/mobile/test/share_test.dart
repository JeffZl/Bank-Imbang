import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

import 'helpers.dart';

class _FakeShare extends SharePlatform {
  final shared = <ShareParams>[];

  @override
  Future<ShareResult> share(ShareParams params) async {
    shared.add(params);
    return const ShareResult('', ShareResultStatus.success);
  }
}

void main() {
  setUpAll(loadFonts);

  testWidgets('a receipt is shared as a picture named after its reference', (tester) async {
    final share = _FakeShare();
    SharePlatform.instance = share;
    await pumpBank(tester, saved: {'locale': 'en'}, location: '/slip/t1');
    await tester.runAsync(() async {
      await tester.tap(find.text('Share receipt'));
      for (var i = 0; i < 50 && share.shared.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final file = share.shared.single.files!.single;
      expect(share.shared.single.fileNameOverrides, ['bank-imbang-TRF-20260115-000482.png']);
      final codec = await ui.instantiateImageCodec(await file.readAsBytes());
      final image = (await codec.getNextFrame()).image;
      // The 328 px slip and 16 px on each side, at three times the size.
      expect(image.width, 1080);
    });
    await tester.pumpAndSettle();
  });
}
