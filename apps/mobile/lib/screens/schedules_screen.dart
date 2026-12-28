import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../money.dart';
import '../theme/theme.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/screen.dart';
import '../widgets/states.dart';
import 'transfer_screen.dart';

/// Transfers that run by themselves, and what became of them.
class SchedulesScreen extends ConsumerStatefulWidget {
  const SchedulesScreen({super.key});

  @override
  ConsumerState<SchedulesScreen> createState() => _SchedulesScreenState();
}

class _SchedulesScreenState extends ConsumerState<SchedulesScreen> {
  bool _busy = false;
  Json? _refusal;

  Future<void> _cancel(Json item) async {
    final t = L10n.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.scheduleCancelTitle, style: context.text.titleLarge),
        content: Text(
          t.scheduleCancelBody(
            formatRupiah(item['amount'] as int),
            (item['to'] as Json)['name'] as String,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t.scheduleKeep)),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t.scheduleConfirm),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() {
      _busy = true;
      _refusal = null;
    });
    Json reply;
    try {
      // Cancelling twice changes nothing, so trying again is safe.
      reply = await ref.read(bankProvider).call('cancel_schedule', {'p_id': item['id']});
    } on ApiException catch (error) {
      reply = {'code': error.problem.name};
    }
    if (!mounted) return;
    ref
      ..invalidate(schedulesProvider)
      ..invalidate(homeProvider);
    setState(() {
      _busy = false;
      _refusal = reply['code'] == 'ok' ? null : reply;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return FlowPage(
      title: t.schedules,
      children: [
        AsyncBody(
          value: ref.watch(schedulesProvider),
          onRetry: () => ref.invalidate(schedulesProvider),
          rows: 4,
          builder: (data) {
            final items = (data['items'] as List).cast<Json>();
            final active = [
              for (final i in items)
                if (i['status'] == 'active') i,
            ];
            final ended = [
              for (final i in items)
                if (i['status'] != 'active') i,
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 24,
              children: [
                FilledButton(
                  onPressed: online ? () => context.push('/schedules/new') : null,
                  child: Text(t.scheduleNew),
                ),
                if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
                if (active.isEmpty)
                  StateMessage(kind: .empty, title: t.scheduleNone, body: t.scheduleNoneBody)
                else
                  RowList([
                    for (final item in active)
                      _Schedule(item, onCancel: online && !_busy ? () => _cancel(item) : null),
                  ]),
                Text(
                  t.scheduleRuns,
                  style: context.text.bodySmall!.copyWith(color: context.colors.mutedText),
                ),
                if (ended.isNotEmpty)
                  Section(
                    title: t.scheduleEnded,
                    child: RowList([for (final item in ended) _Schedule(item)]),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Schedule extends StatelessWidget {
  const _Schedule(this.item, {this.onCancel});

  final Json item;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final to = item['to'] as Json;
    final last = item['lastDate'] as String?;
    final sent = const {'ok', 'held'}.contains(item['lastCode']);
    final transfer = item['lastTransferId'];
    return Row(
      children: [
        Expanded(
          child: TapRow(
            title: to['name'] as String,
            amount: formatRupiah(item['amount'] as int),
            details: [
              '${to['bank'] ?? t.appName}  ${to['number']}',
              if (item['nextDate'] case final String next)
                '${repeatName(t, item['repeat'] as String)}. '
                    '${t.scheduleOn(formatDate(context, next))}'
              else if (item['status'] == 'cancelled')
                t.scheduleCancelled,
              if (last != null)
                '${t.scheduleLast(formatDate(context, last))}, '
                    '${sent ? t.scheduleLastOk : t.scheduleLastFailed}',
              if ((item['note'] as String).isNotEmpty) item['note'] as String,
            ],
            onTap: transfer == null ? null : () => context.push('/slip/t$transfer'),
          ),
        ),
        if (item['status'] == 'active')
          IconButton(
            tooltip: t.scheduleCancel(to['name'] as String),
            icon: const Icon(Icons.close),
            onPressed: onCancel,
          ),
      ],
    );
  }
}
