import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';

enum TransferStatus { completed, held, processing, rejected, returned, expired, frozen }

class StatusLabel extends StatelessWidget {
  const StatusLabel(this.status, {super.key});

  final TransferStatus status;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final c = context.colors;
    final (icon, label, color, background) = switch (status) {
      .completed => (Icons.check_circle_outline, t.statusCompleted, c.success, c.successSubtle),
      .held => (Icons.hourglass_empty, t.statusHeld, c.waiting, c.waitingSubtle),
      .processing => (Icons.autorenew, t.statusProcessing, c.waiting, c.waitingSubtle),
      .rejected => (Icons.cancel_outlined, t.statusRejected, c.error, c.errorSubtle),
      .returned => (Icons.undo, t.statusReturned, c.primary, c.primarySubtle),
      .expired => (Icons.schedule, t.statusExpired, c.mutedText, c.background),
      .frozen => (Icons.ac_unit, t.statusFrozen, c.error, c.errorSubtle),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Icon(icon, size: 18, color: color),
          Flexible(
            child: Text(
              label,
              style: context.text.bodySmall!.copyWith(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
