import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../session.dart';
import '../theme/theme.dart';

/// Signs the visitor in, and says so only when that does not work.
class SessionNotice extends ConsumerWidget {
  const SessionNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    if (session.isLoading || !session.hasError) return const SizedBox.shrink();

    final t = L10n.of(context);
    final c = context.colors;
    final error = session.error;
    final problem = error is SessionException ? error.problem : SessionProblem.failed;
    final (message, color, background) = switch (problem) {
      .offline => (t.offlineTitle, c.waiting, c.waitingSubtle),
      .rateLimited => (t.sessionRateLimited, c.error, c.errorSubtle),
      .unconfigured => (t.sessionUnconfigured, c.error, c.errorSubtle),
      .failed => (t.sessionFailed, c.error, c.errorSubtle),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        color: background,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        constraints: const BoxConstraints(minHeight: 52),
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: Text(message, style: context.text.bodySmall!.copyWith(color: color)),
            ),
            if (problem != .unconfigured)
              TextButton(
                onPressed: () => ref.invalidate(sessionProvider),
                child: Text(t.retry),
              ),
          ],
        ),
      ),
    );
  }
}
