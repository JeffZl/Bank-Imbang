import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/l10n.dart';
import 'screens/not_ready_screen.dart';
import 'screens/preview_screen.dart';
import 'screens/profile_screen.dart';
import 'settings.dart';
import 'shell.dart';
import 'theme/theme.dart';

GoRouter createRouter({String initialLocation = '/home'}) => GoRouter(
  initialLocation: initialLocation,
  routes: [
    GoRoute(path: '/', redirect: (_, _) => '/home'),
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => AppShell(shell: shell),
      branches: [
        _branch('/home', (_) => NotReadyScreen(title: (t) => t.navHome)),
        _branch('/activity', (_) => NotReadyScreen(title: (t) => t.navActivity)),
        _branch('/qr', (_) => NotReadyScreen(title: (t) => t.navQr)),
        _branch('/card', (_) => NotReadyScreen(title: (t) => t.navCard)),
        _branch('/profile', (_) => const ProfileScreen(), [
          // Development only: release builds do not contain this screen.
          if (kDebugMode) GoRoute(path: 'preview', builder: (_, _) => const PreviewScreen()),
        ]),
      ],
    ),
  ],
);

StatefulShellBranch _branch(
  String path,
  WidgetBuilder builder, [
  List<RouteBase> routes = const [],
]) => StatefulShellBranch(
  routes: [GoRoute(path: path, builder: (context, _) => builder(context), routes: routes)],
);

final routerProvider = Provider<GoRouter>((ref) {
  final router = createRouter();
  ref.onDispose(router.dispose);
  return router;
});

class BankApp extends ConsumerWidget {
  const BankApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    onGenerateTitle: (context) => L10n.of(context).appName,
    debugShowCheckedModeBanner: false,
    locale: ref.watch(localeProvider),
    supportedLocales: supportedLocales,
    localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
    theme: bankTheme(Brightness.light),
    darkTheme: bankTheme(Brightness.dark),
    themeMode: ref.watch(themeModeProvider),
    themeAnimationDuration: BankMotion.normal,
    routerConfig: ref.watch(routerProvider),
  );
}
