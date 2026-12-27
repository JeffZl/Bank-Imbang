import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../messages.dart';
import '../money.dart';
import '../transfer.dart';
import 'states.dart';

/// On the home screen: a transfer without an answer, or the answer that came
/// after the visitor left the transfer screen.
class TransferNotice extends ConsumerWidget {
  const TransferNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(transferProvider).value ?? const TransferState();
    final t = L10n.of(context);
    final notifier = ref.read(transferProvider.notifier);
    final close = TextButton(onPressed: notifier.dismiss, child: Text(t.close));

    final Widget message;
    if (state.pending case final pending? when state.unknown) {
      message = StateMessage(
        kind: .waiting,
        title: t.unknownTitle,
        body: t.unknownBody(formatRupiah(pending.amount), pending.name),
        action: OutlinedButton(onPressed: notifier.settle, child: Text(t.checkNow)),
      );
    } else if ((state.transfer, state.result) case (final transfer?, final result?)) {
      final amount = formatRupiah(transfer.amount);
      message = switch (result['code']) {
        'ok' || 'held' => StateMessage(
          kind: result['code'] == 'ok' ? .done : .waiting,
          title: result['code'] == 'ok' ? t.doneTitle : t.heldTitle,
          body: t.transferSummary(amount, transfer.name),
          action: Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: () {
                  notifier.dismiss();
                  context.push('/slip/t${result['transferId']}');
                },
                child: Text(t.seeSlip),
              ),
              close,
            ],
          ),
        ),
        'not_sent' => StateMessage(
          kind: .error,
          title: t.notSentTitle,
          body: t.notSentBody(amount, transfer.name),
          action: close,
        ),
        _ => StateMessage(
          kind: .error,
          title: t.errorTitle,
          body: '${replyMessage(context, result)} ${t.errorBody}',
          action: close,
        ),
      };
    } else {
      return const SizedBox.shrink();
    }
    return Padding(padding: const EdgeInsets.only(bottom: 20), child: message);
  }
}
