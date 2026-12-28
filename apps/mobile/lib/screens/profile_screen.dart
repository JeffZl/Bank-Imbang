import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../dates.dart';
import '../l10n/l10n.dart';
import '../sandbox.dart';
import '../settings.dart';
import '../theme/theme.dart';
import '../widgets/layout.dart';
import '../widgets/screen.dart';
import 'gate.dart';
import 'security_screen.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    final sandbox = ref.watch(sandboxProvider).value;
    return ScreenBody(
      title: t.navProfile,
      children: [
        if (sandbox != null) ...[PersonChoice(sandbox), const SizedBox(height: 24)],
        if (sandbox?.person != null) ...[const SecurityLinks(), const SizedBox(height: 24)],
        Choices<Locale?>(
          title: t.language,
          value: ref.watch(localeProvider),
          // Each language is named in itself, so people can find their own.
          options: {
            null: t.languageDevice,
            const Locale('id'): 'Bahasa Indonesia',
            const Locale('en'): 'English',
            const Locale('zh'): '简体中文',
          },
          onChanged: ref.read(localeProvider.notifier).choose,
        ),
        const SizedBox(height: 24),
        Choices<ThemeMode>(
          title: t.theme,
          value: ref.watch(themeModeProvider),
          options: {
            ThemeMode.system: t.themeSystem,
            ThemeMode.light: t.themeLight,
            ThemeMode.dark: t.themeDark,
          },
          onChanged: ref.read(themeModeProvider.notifier).choose,
        ),
        const SizedBox(height: 24),
        if (sandbox != null) ...[JoinForm(title: t.joinOther), const SizedBox(height: 24)],
        Text(
          [
            t.simulationNotice,
            if (sandbox != null) t.expiresAt(formatDateTime(context, sandbox.expiresAt)),
          ].join(' '),
          style: context.text.bodySmall!.copyWith(color: context.colors.mutedText),
        ),
        if (kDebugMode) ...[
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: () => context.go('/profile/preview'),
            child: Text(t.previewTitle),
          ),
        ],
      ],
    );
  }
}
