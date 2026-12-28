import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../money.dart';
import '../transfer.dart';
import 'states.dart';

/// On the home screen: a request without an answer, or the answer that came
/// after the visitor left its screen.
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
        body: t.unknownBody(requestWords(t, pending).what),
        action: OutlinedButton(onPressed: notifier.settle, child: Text(t.checkNow)),
      );
    } else if ((state.request, state.result) case (final request?, final result?)) {
      final words = requestWords(t, request);
      final transferId = result['transferId'];
      final slip = result['slip'] as Json?;
      message = switch (result['code']) {
        'ok' || 'held' => StateMessage(
          kind: result['code'] == 'ok' && slip?['status'] != 'processing' ? .done : .waiting,
          title: slip == null
              ? (result['code'] == 'ok' ? words.done : t.heldTitle)
              : transferOutcome(context, slip).title,
          body: t.transferSummary(formatRupiah(request.amount), request.name),
          action: Wrap(
            spacing: 8,
            children: [
              if (slip != null || transferId != null)
                OutlinedButton(
                  onPressed: () {
                    notifier.dismiss();
                    context.push('/slip/${slip?['id'] ?? 't$transferId'}');
                  },
                  child: Text(t.seeSlip),
                ),
              close,
            ],
          ),
        ),
        'not_sent' => StateMessage(
          kind: .error,
          title: words.notSent,
          body: t.notSentBody(words.what),
          action: close,
        ),
        _ => StateMessage(
          kind: .error,
          title: words.failed,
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
