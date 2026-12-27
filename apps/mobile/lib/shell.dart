import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'bank_data.dart';
import 'l10n/l10n.dart';
import 'sandbox.dart';
import 'theme/theme.dart';
import 'widgets/brand.dart';
import 'widgets/offline_banner.dart';

typedef _Destination = ({IconData icon, IconData activeIcon, String label});

List<_Destination> _destinations(L10n t) => [
  (icon: Icons.home_outlined, activeIcon: Icons.home, label: t.navHome),
  (icon: Icons.receipt_long_outlined, activeIcon: Icons.receipt_long, label: t.navActivity),
  (icon: Icons.qr_code_scanner, activeIcon: Icons.qr_code_scanner, label: t.navQr),
  (icon: Icons.credit_card_outlined, activeIcon: Icons.credit_card, label: t.navCard),
  (icon: Icons.person_outline, activeIcon: Icons.person, label: t.navProfile),
];

const _qrIndex = 2;

/// Phone: bottom bar with QR in the center. Tablet and desktop: side rail.
class AppShell extends StatelessWidget {
  const AppShell({required this.shell, super.key});

  final StatefulNavigationShell shell;

  void _open(int index) => shell.goBranch(index, initialLocation: index == shell.currentIndex);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= BankSize.tablet;
    final destinations = _destinations(L10n.of(context));
    final items = [
      for (final (i, d) in destinations.indexed)
        _NavItem(
          destination: d,
          selected: i == shell.currentIndex,
          emphasized: i == _qrIndex,
          onTap: () => _open(i),
        ),
    ];
    final content = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: BankSize.contentMaxWidth),
        child: shell,
      ),
    );
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const _TopBar(),
            const OfflineBanner(),
            Expanded(
              child: wide
                  ? Row(
                      children: [
                        _SideRail(items: items),
                        Expanded(child: content),
                      ],
                    )
                  : content,
            ),
          ],
        ),
      ),
      bottomNavigationBar: wide ? null : _BottomBar(items: items),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 52),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    decoration: BoxDecoration(
      color: context.colors.surface,
      border: Border(bottom: BorderSide(color: context.colors.border)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Row(
            children: [
              const BrandMark(),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  L10n.of(context).appName,
                  style: context.text.titleMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              const SimulationLabel(),
            ],
          ),
        ),
        const _Bell(),
      ],
    ),
  );
}

/// Opens the notifications, with the number of new ones.
class _Bell extends ConsumerWidget {
  const _Bell();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(sandboxProvider).value?.person == null) return const SizedBox(height: 44);
    final t = L10n.of(context);
    final unread = ref.watch(homeProvider.select((home) => home.value?.unread)) ?? 0;
    return IconButton(
      tooltip: unread == 0 ? t.notifications : '${t.notifications}: ${t.unreadCount(unread)}',
      onPressed: () => context.push('/notifications'),
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text('$unread'),
        backgroundColor: context.colors.primary,
        textColor: context.colors.onPrimary,
        child: const Icon(Icons.notifications_outlined),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.items});

  final List<Widget> items;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.colors.surface,
      border: Border(top: BorderSide(color: context.colors.border)),
    ),
    child: SafeArea(
      top: false,
      child: Row(children: [for (final item in items) Expanded(child: item)]),
    ),
  );
}

class _SideRail extends StatelessWidget {
  const _SideRail({required this.items});

  final List<Widget> items;

  @override
  Widget build(BuildContext context) => Container(
    width: 96,
    height: double.infinity,
    decoration: BoxDecoration(
      color: context.colors.surface,
      border: Border(right: BorderSide(color: context.colors.border)),
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: items),
    ),
  );
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.emphasized,
    required this.onTap,
  });

  final _Destination destination;
  final bool selected;

  /// QR is the one filled item in the bar.
  final bool emphasized;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = selected ? c.primary : c.mutedText;
    return Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 2,
                children: [
                  Container(
                    width: 48,
                    height: 32,
                    decoration: BoxDecoration(
                      color: emphasized ? c.primary : (selected ? c.primarySubtle : null),
                      borderRadius: BorderRadius.circular(BankSize.radius),
                    ),
                    child: Icon(
                      selected ? destination.activeIcon : destination.icon,
                      color: emphasized ? c.onPrimary : color,
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      destination.label,
                      maxLines: 1,
                      style: context.text.bodySmall!.copyWith(
                        color: color,
                        fontWeight: selected ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
