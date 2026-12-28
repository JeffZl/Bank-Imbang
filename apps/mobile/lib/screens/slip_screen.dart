import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bank_data.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/slip_view.dart';
import '../widgets/states.dart';

class SlipScreen extends ConsumerWidget {
  const SlipScreen({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) => FlowPage(
    title: L10n.of(context).slipTitle,
    children: [
      AsyncBody(
        value: ref.watch(slipProvider(id)),
        onRetry: () => ref.invalidate(slipProvider(id)),
        rows: 5,
        builder: (slip) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 20,
          children: [
            // Where the money is, for as long as that is a question.
            if (slip['kind'] == 'transfer' && slip['direction'] == 'out')
              if (transferOutcome(context, slip) case (:final title, :final String body))
                StateMessage(
                  kind: const {'held', 'processing'}.contains(slip['status'])
                      ? .waiting
                      : .returned,
                  title: title,
                  body: body,
                ),
            SlipView(slip),
          ],
        ),
      ),
    ],
  );
}
