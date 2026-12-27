import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';
import 'brand.dart';
import 'offline_banner.dart';

/// A full screen above the tabs, with one task.
class FlowPage extends StatelessWidget {
  const FlowPage({
    required this.title,
    required this.children,
    this.onBack,
    this.canGoBack = true,
    super.key,
  });

  final String title;
  final List<Widget> children;

  /// Replaces leaving the page, for example to go back one step.
  final VoidCallback? onBack;
  final bool canGoBack;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
            decoration: BoxDecoration(
              color: context.colors.surface,
              border: Border(bottom: BorderSide(color: context.colors.border)),
            ),
            child: Row(
              spacing: 8,
              children: [
                IconButton(
                  tooltip: L10n.of(context).back,
                  onPressed: canGoBack ? onBack ?? () => leaveFlow(context) : null,
                  icon: const Icon(Icons.arrow_back),
                ),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: context.text.titleMedium),
                  ),
                ),
                const SimulationLabel(),
              ],
            ),
          ),
          const OfflineBanner(),
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
                  children: children,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Back to where the visitor came from. A page opened by its address has no
/// previous page, so it leads home.
void leaveFlow(BuildContext context) => context.canPop() ? context.pop() : context.go('/home');
