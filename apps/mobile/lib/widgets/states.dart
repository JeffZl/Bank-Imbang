import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';

enum StateKind { empty, error, offline, waiting, done, returned }

/// The shared message for a state: what happened and what to do.
class StateMessage extends StatelessWidget {
  const StateMessage({
    required this.kind,
    required this.title,
    required this.body,
    this.action,
    super.key,
  });

  final StateKind kind;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (icon, color) = switch (kind) {
      .empty => (Icons.inbox_outlined, c.mutedText),
      .error => (Icons.error_outline, c.error),
      .offline => (Icons.cloud_off, c.waiting),
      .waiting => (Icons.hourglass_empty, c.waiting),
      .done => (Icons.check_circle_outline, c.success),
      .returned => (Icons.undo, c.primary),
    };
    return Semantics(
      liveRegion: kind != .empty,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(BankSize.radius),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Icon(icon, color: color),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: context.text.titleMedium),
                  Text(body, style: context.text.bodyMedium!.copyWith(color: c.mutedText)),
                  if (action case final action?)
                    Padding(padding: const EdgeInsets.only(top: 12), child: action),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rows that hold the place of a list while it loads.
class LoadingRows extends StatelessWidget {
  const LoadingRows({this.rows = 3, super.key});

  final int rows;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget bar(int flex) => Expanded(
      flex: flex,
      child: Container(
        height: 14,
        decoration: BoxDecoration(color: c.border, borderRadius: BorderRadius.circular(4)),
      ),
    );
    return Semantics(
      label: L10n.of(context).loading,
      child: Column(
        children: [
          for (var i = 0; i < rows; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(children: [bar(4), const Spacer(flex: 3), bar(3)]),
            ),
        ],
      ),
    );
  }
}
