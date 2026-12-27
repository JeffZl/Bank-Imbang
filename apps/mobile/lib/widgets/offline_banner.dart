import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../theme/theme.dart';

/// Without a connection: says so, and how old the data on screen is.
class OfflineBanner extends ConsumerWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(onlineProvider)) return const SizedBox.shrink();
    final t = L10n.of(context);
    final c = context.colors;
    final at = ref.watch(homeProvider.select((home) => home.value?.at));
    return Semantics(
      liveRegion: true,
      child: Container(
        color: c.waitingSubtle,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          spacing: 12,
          children: [
            Icon(Icons.cloud_off, color: c.waiting),
            Expanded(
              child: Text(
                at == null
                    ? t.needConnection
                    : '${t.offlineTitle}. ${t.offlineBody(formatDateTime(context, at))}',
                style: context.text.bodySmall!.copyWith(color: c.waiting),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
