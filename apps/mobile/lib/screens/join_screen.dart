import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../sandbox.dart';
import '../widgets/flow_page.dart';
import '../widgets/states.dart';

/// Opened by a link that carries a demo code, such as the one on the staff
/// website's side-by-side page. Joining the same bank again changes nothing.
class JoinScreen extends ConsumerStatefulWidget {
  const JoinScreen({required this.code, super.key});

  final String code;

  @override
  ConsumerState<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends ConsumerState<JoinScreen> {
  Json? _refusal;

  @override
  void initState() {
    super.initState();
    Future.microtask(_join);
  }

  Future<void> _join() async {
    if (mounted) setState(() => _refusal = null);
    Json reply;
    try {
      // Signs in first, which a new visitor has not done yet.
      await ref.read(sandboxProvider.future);
      reply = await ref.read(sandboxProvider.notifier).join(widget.code);
    } on Exception {
      reply = {'code': 'failed'};
    }
    if (!mounted) return;
    if (reply['code'] == 'ok') return context.go('/home');
    setState(() => _refusal = reply);
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return FlowPage(
      title: t.codeTitle,
      children: [
        if (_refusal case final refusal?)
          StateMessage(
            kind: .error,
            title: t.joinFailed,
            body: replyMessage(context, refusal),
            action: OutlinedButton(onPressed: _join, child: Text(t.retry)),
          )
        else
          const LoadingRows(),
      ],
    );
  }
}
