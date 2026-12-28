import 'package:bank_imbang/api.dart';
import 'package:bank_imbang/app.dart';
import 'package:bank_imbang/l10n/l10n.dart';
import 'package:bank_imbang/lock.dart';
import 'package:bank_imbang/quick_unlock.dart';
import 'package:bank_imbang/session.dart';
import 'package:bank_imbang/settings.dart';
import 'package:bank_imbang/store.dart';
import 'package:bank_imbang/widgets/scanner.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fake_bank.dart';

/// Real fonts, so text takes its true width and overflow tests mean something.
Future<void> loadFonts() async {
  final loader = FontLoader('Public Sans');
  for (final name in ['400Regular', '600SemiBold', '700Bold']) {
    loader.addFont(rootBundle.load('assets/fonts/PublicSans_$name.ttf'));
  }
  await loader.load();
}

Future<SharedPreferencesWithCache> preferencesWith(Map<String, Object> values) {
  SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.withData(values);
  return loadPreferences();
}

/// Answers like the server, without a network.
class FakeBackend implements SessionBackend {
  FakeBackend({this.hasSession = false, List<String?> users = const ['user'], this.problem})
    : _users = [...users];

  final List<String?> _users;
  final calls = <String>[];
  SessionProblem? problem;

  @override
  final bool hasSession;

  @override
  Future<void> signInAnonymously() async {
    calls.add('signIn');
    if (problem case final problem?) throw SessionException(problem);
  }

  @override
  Future<String?> whoami() async => _users.isEmpty ? null : _users.removeAt(0);

  @override
  Future<void> forget() async => calls.add('forget');
}

/// A phone that knows a finger, or not.
class FakeBiometrics implements Biometrics {
  FakeBiometrics({this.known = true, this.matches = true});

  final bool known;
  bool matches;
  int asked = 0;

  @override
  Future<bool> ready() async => known;

  @override
  Future<bool> confirm(L10n t) async {
    asked++;
    return matches;
  }
}

Future<void> pumpBank(
  WidgetTester tester, {
  Size size = const Size(360, 800),
  Map<String, Object> saved = const {},
  String location = '/home',
  double textScale = 1,
  SessionBackend? backend,
  FakeBank? bank,
  LocalStore? store,
  DateTime Function()? clock,
  Biometrics? biometrics,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);

  final preferences = await preferencesWith(saved);
  final router = createRouter(initialLocation: location);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      // A new key each time, so pumping again starts the app again.
      key: UniqueKey(),
      retry: (_, _) => null,
      overrides: [
        preferencesProvider.overrideWithValue(preferences),
        routerProvider.overrideWithValue(router),
        sessionBackendProvider.overrideWithValue(backend ?? FakeBackend()),
        bankServerProvider.overrideWithValue(bank ?? FakeBank()),
        storeProvider.overrideWithValue(store ?? MemoryStore()),
        biometricsProvider.overrideWithValue(biometrics ?? FakeBiometrics(known: false)),
        // No camera here. A tap stands for a code in front of it.
        scannerProvider.overrideWithValue(
          (onCode) => TextButton(
            onPressed: () => onCode('IMBANG:1058568088:75000'),
            child: const Text('CAMERA'),
          ),
        ),
        clockProvider.overrideWithValue(clock ?? () => DateTime.utc(2026, 1, 15, 4)),
      ],
      child: const BankApp(),
    ),
  );
  await tester.pumpAndSettle();
}

ThemeData themeOf(WidgetTester tester) => Theme.of(tester.element(find.byType(Scaffold).first));
