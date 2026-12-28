import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'session.dart';
import 'settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Public Sans'], text);
    // The same license, with another copyright line.
    yield LicenseEntryWithLineBreaks(
      ['Noto Sans SC'],
      "© 2014-2021 Adobe (http://www.adobe.com/), with Reserved Font Name 'Source'.\n"
      '${text.substring(text.indexOf('\n') + 1)}',
    );
  });
  await initializeSupabase();
  final preferences = await loadPreferences();
  runApp(
    ProviderScope(
      // Failures are shown with a button. Retrying by itself is up to the
      // connection and the transfer, which know when it is safe.
      retry: (_, _) => null,
      overrides: [preferencesProvider.overrideWithValue(preferences)],
      child: const BankApp(),
    ),
  );
}
