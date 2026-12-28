import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'bank_data.dart';
import 'l10n/l10n.dart';
import 'lock.dart';
import 'sandbox.dart';
import 'screens/account_screen.dart';
import 'screens/activity_screen.dart';
import 'screens/bills_screen.dart';
import 'screens/card_screen.dart';
import 'screens/gate.dart';
import 'screens/deposits_screen.dart';
import 'screens/loans_screen.dart';
import 'screens/goals_screen.dart';
import 'screens/home_screen.dart';
import 'screens/join_screen.dart';
import 'screens/lock_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/open_account_screen.dart';
import 'screens/preview_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/qr_screen.dart';
import 'screens/schedules_screen.dart';
import 'screens/security_screen.dart';
import 'screens/slip_screen.dart';
import 'screens/spending_screen.dart';
import 'screens/transfer_screen.dart';
import 'settings.dart';
import 'shell.dart';
import 'theme/theme.dart';
import 'transfer.dart';

GoRouter createRouter({String initialLocation = '/home'}) => GoRouter(
  initialLocation: initialLocation,
  routes: [
    GoRoute(path: '/', redirect: (_, _) => '/home'),
    // Without the gate: these two lead to a bank and a person.
    GoRoute(
      path: '/join/:code',
      // A new code is a new page, which joins again.
      builder: (_, state) =>
          JoinScreen(key: ValueKey(state.uri), code: state.pathParameters['code']!),
    ),
    GoRoute(path: '/open-account', builder: (_, _) => const OpenAccountScreen()),
    _page(
      '/transfer',
      (state) => TransferScreen(
        scanned: state.extra is ScannedRecipient ? state.extra! as ScannedRecipient : null,
      ),
    ),
    _page('/scan', (_) => const ScanScreen()),
    _page('/bills', (_) => const BillsScreen()),
    _page('/schedules', (_) => const SchedulesScreen()),
    _page('/schedules/new', (_) => const TransferScreen(scheduled: true)),
    _page('/loans', (_) => const LoansScreen()),
    _page('/loans/new', (_) => const NewLoanScreen()),
    _page('/loans/:id', (state) => LoanScreen(id: int.tryParse(state.pathParameters['id']!))),
    _page('/deposits', (_) => const DepositsScreen()),
    _page('/deposits/new', (_) => const NewDepositScreen()),
    _page('/deposits/:id', (state) => DepositScreen(id: int.tryParse(state.pathParameters['id']!))),
    _page('/goals', (_) => const GoalsScreen()),
    _page('/goals/:id', (state) => GoalScreen(id: int.tryParse(state.pathParameters['id']!))),
    _page('/card/purchase', (_) => const PurchaseScreen()),
    _page('/card/limits', (_) => const CardLimitsScreen()),
    _page('/card/unblock', (_) => const UnblockCardScreen()),
    _page('/daily-limit', (_) => const DailyLimitScreen()),
    _page('/change-pin', (_) => const ChangePinScreen()),
    _page('/devices', (_) => const DevicesScreen()),
    _page('/quick-unlock', (_) => const QuickUnlockScreen()),
    _page('/spending', (_) => const SpendingScreen()),
    _page('/notifications', (_) => const NotificationsScreen()),
    _page('/slip/:id', (state) => SlipScreen(id: state.pathParameters['id']!)),
    _page('/account/:id', (state) => AccountScreen(id: int.tryParse(state.pathParameters['id']!))),
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => AppShell(shell: shell),
      branches: [
        _branch('/home', (_) => const SandboxGate(child: HomeScreen())),
        _branch('/activity', (_) => const SandboxGate(child: ActivityScreen())),
        _branch('/qr', (_) => const SandboxGate(child: QrScreen())),
        _branch('/card', (_) => const SandboxGate(child: CardScreen())),
        _branch('/profile', (_) => const ProfileScreen(), [
          // Development only: release builds do not contain this screen.
          if (kDebugMode) GoRoute(path: 'preview', builder: (_, _) => const PreviewScreen()),
        ]),
      ],
    ),
  ],
);

/// A full screen above the tabs.
GoRoute _page(String path, Widget Function(GoRouterState state) builder) => GoRoute(
  path: path,
  builder: (_, state) => SandboxGate(child: builder(state)),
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

final _messenger = GlobalKey<ScaffoldMessengerState>();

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
    scaffoldMessengerKey: _messenger,
    builder: (_, child) => _AppFrame(child: child!),
  );
}

/// What runs on every screen: live updates, a transfer that still needs its
/// answer, the lock, and the notice about something new.
class _AppFrame extends ConsumerWidget {
  const _AppFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref
      ..watch(liveUpdatesProvider)
      ..watch(transferProvider.select((_) => null))
      ..listen(homeProvider.select((home) => home.value), (before, now) {
        if (before == null || now == null || before.channel != now.channel) return;
        if (now.unread > before.unread) _announce(context, ref, now.unread);
      });

    final locked = ref.watch(lockProvider).value;
    final sandbox = ref.watch(sandboxProvider);
    // Nothing is shown before it is known whether the app is locked.
    if (locked == null) return ColoredBox(color: context.colors.background);
    final cover = locked && sandbox.value?.person != null;
    if (locked && sandbox.hasValue && sandbox.value?.person == null) {
      // No person, so nothing to protect. The next one starts unlocked.
      Future.microtask(ref.read(lockProvider.notifier).release);
    }
    return Stack(
      children: [
        // The screens stay as they were, but nothing can reach them.
        ExcludeSemantics(
          excluding: cover,
          child: ExcludeFocus(excluding: cover, child: child),
        ),
        if (cover) Positioned.fill(child: Overlay.wrap(child: const LockScreen())),
      ],
    );
  }

  void _announce(BuildContext context, WidgetRef ref, int count) {
    final t = L10n.of(context);
    _messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          // It would cover the buttons at the bottom until someone closes it.
          persist: false,
          content: Text(t.unreadCount(count)),
          action: SnackBarAction(
            label: t.seeAll,
            onPressed: () => ref.read(routerProvider).push('/notifications'),
          ),
        ),
      );
  }
}
