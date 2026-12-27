import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bank_data.dart';
import '../l10n/l10n.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/slip_view.dart';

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
        builder: SlipView.new,
      ),
    ],
  );
}
