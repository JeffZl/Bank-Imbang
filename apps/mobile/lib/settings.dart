import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Indonesian comes first, so it is the fallback for unsupported languages.
const supportedLocales = [Locale('id'), Locale('en'), Locale('zh')];

/// Loaded in main() before the first frame, so saved choices apply at once.
final preferencesProvider = Provider<SharedPreferencesWithCache>(
  (ref) => throw UnimplementedError('Override preferencesProvider in main()'),
);

Future<SharedPreferencesWithCache> loadPreferences() => SharedPreferencesWithCache.create(
  cacheOptions: const SharedPreferencesWithCacheOptions(
    allowList: {'locale', 'theme', 'hide_balance'},
  ),
);

final localeProvider = NotifierProvider<LocaleNotifier, Locale?>(LocaleNotifier.new);

/// The chosen language, or null to follow the device.
class LocaleNotifier extends Notifier<Locale?> {
  @override
  Locale? build() {
    final saved = ref.watch(preferencesProvider).getString('locale');
    return supportedLocales.where((l) => l.languageCode == saved).firstOrNull;
  }

  Future<void> choose(Locale? locale) async {
    state = locale;
    final preferences = ref.read(preferencesProvider);
    locale == null
        ? await preferences.remove('locale')
        : await preferences.setString('locale', locale.languageCode);
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final saved = ref.watch(preferencesProvider).getString('theme');
    return ThemeMode.values.asNameMap()[saved] ?? ThemeMode.system;
  }

  Future<void> choose(ThemeMode mode) async {
    state = mode;
    await ref.read(preferencesProvider).setString('theme', mode.name);
  }
}

final hideBalanceProvider = NotifierProvider<HideBalanceNotifier, bool>(HideBalanceNotifier.new);

class HideBalanceNotifier extends Notifier<bool> {
  @override
  bool build() => ref.watch(preferencesProvider).getBool('hide_balance') ?? false;

  Future<void> toggle() async {
    state = !state;
    await ref.read(preferencesProvider).setBool('hide_balance', state);
  }
}
