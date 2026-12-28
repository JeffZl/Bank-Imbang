import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../money.dart';
import '../theme/theme.dart';
import '../transfer.dart';
import 'async_body.dart';
import 'flow_page.dart';
import 'layout.dart';
import 'pin_pad.dart';
import 'slip_view.dart';
import 'states.dart';

/// Everything to show before money moves, and the request that then moves it.
class MoneyDraft {
  const MoneyDraft({
    required this.heading,
    required this.rows,
    required this.button,
    required this.request,
    this.prompt,
    this.notice,
  });

  final String heading;
  final List<Widget> rows;

  /// Names the action and the amount.
  final String button;

  /// Above the PIN. Null when this needs no PIN.
  final String? prompt;
  final Widget? notice;

  /// Gets the idempotency key, which stays the same for this draft.
  final MoneyRequest Function(String key) request;
}

/// Choose, review, PIN, result. Every screen that moves money uses this, so a
/// lost connection is handled in one place.
class MoneyFlow extends ConsumerStatefulWidget {
  const MoneyFlow({
    required this.title,
    required this.onDone,
    required this.builder,
    this.onBack,
    super.key,
  });

  final String title;

  /// Where to go after the result was read.
  final VoidCallback onDone;

  /// The first steps. They end with a draft.
  final Widget Function(void Function(MoneyDraft draft) review) builder;

  /// Back within the first steps. Null: leave.
  final VoidCallback? onBack;

  @override
  ConsumerState<MoneyFlow> createState() => _MoneyFlowState();
}

class _MoneyFlowState extends ConsumerState<MoneyFlow> {
  MoneyDraft? _draft;
  String _key = '';
  bool _pin = false;
  Json? _refusal;

  void _review(MoneyDraft draft) => setState(() {
    _draft = draft;
    // One key per reviewed request, kept when the PIN was wrong.
    _key = newRequestKey();
    _pin = false;
    _refusal = null;
  });

  void _back() {
    if (_draft == null) return (widget.onBack ?? () => leaveFlow(context))();
    setState(() {
      _pin ? _pin = false : _draft = null;
      _refusal = null;
    });
  }

  Future<void> _send([String? pin]) async {
    final reply = await ref.read(transferProvider.notifier).send(_draft!.request(_key), pin);
    // Only these come back to the last step. Every other answer has its own view.
    const again = {'wrong_pin', 'pin_locked', 'failed'};
    if (!mounted) return;
    setState(() {
      _refusal = again.contains(reply['code']) ? reply : null;
      // Finished, or waiting for its answer. The next one starts at the beginning.
      if (_refusal == null) _draft = null;
    });
  }

  void _finish() {
    ref.read(transferProvider.notifier).dismiss();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(transferProvider);
    final state = current.value;
    if (state == null) {
      return FlowPage(
        title: widget.title,
        children: [
          AsyncBody(
            value: current,
            onRetry: () => ref.invalidate(transferProvider),
            builder: (_) => const SizedBox.shrink(),
          ),
        ],
      );
    }
    if (state.sending) {
      return PopScope(
        canPop: false,
        child: FlowPage(
          title: widget.title,
          canGoBack: false,
          children: [_Sending(state.pending!)],
        ),
      );
    }
    if (state.pending case final pending?) {
      // Leaving is fine: the home screen keeps showing it.
      return FlowPage(title: widget.title, children: [_Unknown(pending)]);
    }
    if ((state.request, state.result) case (final sent?, final result?)) {
      return PopScope(
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) ref.read(transferProvider.notifier).dismiss();
        },
        child: FlowPage(
          title: widget.title,
          onBack: _finish,
          children: [_Result(sent, result, onDone: _finish)],
        ),
      );
    }
    return PopScope(
      canPop: _draft == null && widget.onBack == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: FlowPage(
        title: widget.title,
        onBack: _back,
        children: [
          if (_draft case final draft?)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 20,
              children: _pin ? _pinStep(draft) : _reviewStep(draft),
            )
          else
            widget.builder(_review),
        ],
      ),
    );
  }

  Widget _heading(String text) =>
      Semantics(header: true, child: Text(text, style: context.text.titleLarge));

  List<Widget> _reviewStep(MoneyDraft draft) {
    final online = ref.watch(onlineProvider);
    return [
      _heading(draft.heading),
      Panel(child: Column(children: draft.rows)),
      ?draft.notice,
      if (_refusal case final refusal?)
        StateMessage(
          kind: .error,
          title: L10n.of(context).failedOther,
          body: replyMessage(context, refusal),
        ),
      FilledButton(
        onPressed: !online
            ? null
            : draft.prompt == null
            ? _send
            : () => setState(() => _pin = true),
        child: Text(draft.button),
      ),
    ];
  }

  List<Widget> _pinStep(MoneyDraft draft) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return [
      _heading(t.pinTitle),
      Text(draft.prompt!, style: context.text.bodyLarge),
      PinPad(
        onDone: _send,
        enabled: online,
        message: !online
            ? t.needConnection
            : _refusal == null
            ? null
            : replyMessage(context, _refusal!),
      ),
    ];
  }
}

class _Sending extends StatelessWidget {
  const _Sending(this.request);

  final MoneyRequest request;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final amount = formatRupiah(request.amount);
    return Semantics(
      liveRegion: true,
      child: Column(
        spacing: 20,
        children: [
          const SizedBox(height: 40),
          const CircularProgressIndicator(),
          Text(
            request.action == .transfer ? t.sendingAmount(amount) : t.workingAmount(amount),
            textAlign: TextAlign.center,
            style: context.text.titleMedium,
          ),
        ],
      ),
    );
  }
}

/// No answer came. Says so, checks by itself, and never offers to send again.
class _Unknown extends ConsumerWidget {
  const _Unknown(this.request);

  final MoneyRequest request;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    return StateMessage(
      kind: .waiting,
      title: t.unknownTitle,
      body: t.unknownBody(requestWords(t, request).what),
      action: OutlinedButton(
        onPressed: ref.read(transferProvider.notifier).settle,
        child: Text(t.checkNow),
      ),
    );
  }
}

class _Result extends ConsumerWidget {
  const _Result(this.request, this.result, {required this.onDone});

  final MoneyRequest request;
  final Json result;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    final words = requestWords(t, request);
    var slip = result['slip'] as Json?;
    // A decision or the other bank's answer may arrive while this is still open.
    if (const {'held', 'processing'}.contains(slip?['status'])) {
      slip = ref.watch(slipProvider(slip!['id'] as String)).value ?? slip;
    }
    // Closing a goal also moves money, but the closing is what was asked for.
    final outcome = slip == null || request.action == .goalClose
        ? null
        : transferOutcome(context, slip);
    final done = FilledButton(onPressed: onDone, child: Text(t.done));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: switch (result['code']) {
        'ok' || 'held' => [
          Semantics(
            header: true,
            liveRegion: true,
            child: Text(
              outcome?.title ?? (result['code'] == 'ok' ? words.done : t.heldTitle),
              style: context.text.titleLarge,
            ),
          ),
          if (outcome?.body case final body?) Text(body, style: context.text.bodyMedium),
          if (slip != null)
            SlipView(slip)
          else if (request.action == .schedule)
            Text(
              t.transferSummary(formatRupiah(request.amount), request.name),
              style: context.text.bodyLarge,
            )
          else if (request.action == .loanApply)
            Text(t.doneLoanApplyBody, style: context.text.bodyLarge),
          done,
        ],
        'not_sent' => [
          StateMessage(kind: .error, title: words.notSent, body: t.notSentBody(words.what)),
          done,
        ],
        _ => [
          StateMessage(
            kind: .error,
            title: words.failed,
            body: '${replyMessage(context, result)} ${t.errorBody}',
          ),
          done,
        ],
      },
    );
  }
}
