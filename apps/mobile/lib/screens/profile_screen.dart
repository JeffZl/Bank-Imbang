import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../settings.dart';
import '../theme/theme.dart';
import '../widgets/screen.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    return ScreenBody(
      title: t.navProfile,
      children: [
        _Choices<Locale?>(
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
        _Choices<ThemeMode>(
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
        Text(
          t.simulationNotice,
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

class _Choices<T> extends StatelessWidget {
  const _Choices({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String title;
  final T value;
  final Map<T, String> options;
  final void Function(T value) onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Text(title, style: context.text.titleMedium),
      Material(
        color: context.colors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: context.colors.border),
          borderRadius: BorderRadius.circular(BankSize.radius),
        ),
        child: Column(
          children: [
            for (final MapEntry(:key, value: label) in options.entries)
              Semantics(
                inMutuallyExclusiveGroup: true,
                checked: key == value,
                child: ListTile(
                  title: Text(label, style: context.text.bodyLarge),
                  trailing: key == value ? Icon(Icons.check, color: context.colors.primary) : null,
                  onTap: () => onChanged(key),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}
