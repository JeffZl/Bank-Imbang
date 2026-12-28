import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../l10n/l10n.dart';
import 'states.dart';

/// The camera view. Replaced in tests, where there is no camera.
final scannerProvider = Provider<Widget Function(void Function(String text) onCode)>(
  (ref) =>
      (onCode) => _Scanner(onCode),
);

class _Scanner extends StatefulWidget {
  const _Scanner(this.onCode);

  final void Function(String text) onCode;

  @override
  State<_Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<_Scanner> {
  late final MobileScannerController _controller;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      // This reader works in every browser from one file, which we serve
      // ourselves. The others load theirs from another company's server.
      MobileScannerPlatform.instance
        ..setWebBarcodeReader(WebBarcodeReader.zxingJs)
        ..setBarcodeLibraryScriptUrl('zxing/zxing-0.23.0.min.js');
    }
    _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return MobileScanner(
      controller: _controller,
      onDetect: (capture) {
        final text = capture.barcodes.firstOrNull?.rawValue;
        if (text != null) widget.onCode(text);
      },
      errorBuilder: (_, _) => SingleChildScrollView(
        child: StateMessage(kind: .error, title: t.qrNoCamera, body: t.qrNoCameraBody),
      ),
    );
  }
}
