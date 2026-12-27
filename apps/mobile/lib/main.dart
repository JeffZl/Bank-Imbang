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
