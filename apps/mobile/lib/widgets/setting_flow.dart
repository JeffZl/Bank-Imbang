import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../theme/theme.dart';
import 'flow_page.dart';
import 'pin_pad.dart';
import 'states.dart';

/// A setting that needs the PIN. Saving the same one twice changes nothing, so
/// unlike money it can simply be tried again.
class SettingFlow extends ConsumerStatefulWidget {
  const SettingFlow({
    required this.title,
    required this.function,
    required this.doneTitle,
    this.builder,
    super.key,
  });

  final String title;

  /// The server's function. It gets the chosen values and the PIN.
  final String function;
  final String doneTitle;

  /// Chooses the values. Null: only the PIN is needed.
  final Widget Function(void Function(Json args) save, String? message)? builder;

  @override
  ConsumerState<SettingFlow> createState() => _SettingFlowState();
}

class _SettingFlowState extends ConsumerState<SettingFlow> {
  late Json? _args = widget.builder == null ? const {} : null;
  Json? _refusal;
  bool _done = false;

  /// Null goes back to choosing.
  void _use(Json? args) => setState(() {
    _args = args;
    _refusal = null;
  });

  void _back() =>
      widget.builder == null || _args == null || _done ? leaveFlow(context) : _use(null);

  Future<void> _save(String pin) async {
    Json reply;
    try {
      reply = await ref.read(bankProvider).call(widget.function, {..._args!, 'p_pin': pin});
    } on ApiException catch (error) {
      reply = {'code': error.problem.name};
    }
    if (!mounted) return;
    ref
      ..invalidate(cardProvider)
      ..invalidate(dailyLimitProvider);
    const again = {'wrong_pin', 'pin_locked', 'offline', 'failed'};
    setState(() {
      _done = reply['code'] == 'ok';
      _refusal = _done ? null : reply;
      // Refused because of the values, so choose them again.
      if (!_done && !again.contains(reply['code']) && widget.builder != null) _args = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    final message = _refusal == null ? null : replyMessage(context, _refusal!);
    return PopScope(
      canPop: widget.builder == null || _args == null || _done,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: FlowPage(
        title: widget.title,
        onBack: _back,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 20,
            children: _done
                ? [
                    StateMessage(kind: .done, title: widget.doneTitle, body: t.settingSavedBody),
                    FilledButton(onPressed: () => leaveFlow(context), child: Text(t.done)),
                  ]
                : _args == null
                ? [widget.builder!(_use, message)]
                : [
                    Text(t.pinTitle, style: context.text.titleLarge),
                    PinPad(
                      onDone: _save,
                      enabled: online,
                      message: online ? message : t.needConnection,
                    ),
                  ],
          ),
        ],
      ),
    );
  }
}
