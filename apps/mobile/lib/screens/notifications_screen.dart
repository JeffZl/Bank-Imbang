import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../money.dart';
import '../theme/theme.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/states.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    return FlowPage(
      title: t.notifications,
      children: [
        AsyncBody(
          value: ref.watch(notificationsProvider),
          onRetry: () => ref.invalidate(notificationsProvider),
          rows: 5,
          builder: (items) => items.isEmpty
              ? StateMessage(kind: .empty, title: t.notifEmptyTitle, body: t.notifEmptyBody)
              : Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, item) in items.indexed) ...[
                        if (i > 0) const Divider(),
                        _Notification(item),
                      ],
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _Notification extends StatelessWidget {
  const _Notification(this.item);

  final Json item;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final data = item['data'] as Json;
    final name = data['name'] as String;
    final amount = formatRupiah(data['amount'] as int);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      tileColor: item['unread'] as bool ? context.colors.primarySubtle : null,
      title: Text(switch (item['kind']) {
        'transfer_received' => t.notifReceived(name, amount),
        'transfer_approved' => t.notifApproved(amount, name),
        'transfer_rejected' => t.notifRejected(amount, name),
        'transfer_returned' when data['direction'] == 'in' => t.notifReturnedIn(amount, name),
        'transfer_returned' => t.notifReturnedOut(amount, name),
        _ => t.notifExpired(amount, name),
      }, style: context.text.bodyLarge),
      subtitle: Text(
        formatDateTime(context, DateTime.parse(item['at'] as String)),
        style: context.text.bodySmall!.copyWith(color: context.colors.mutedText),
      ),
      onTap: () => context.push('/slip/${item['slip']}'),
    );
  }
}
