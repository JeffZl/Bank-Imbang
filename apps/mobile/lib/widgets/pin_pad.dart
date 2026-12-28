import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../sandbox.dart';
import '../theme/theme.dart';

/// Six digits, by touch or keyboard. Calls [onDone] with the last one.
class PinPad extends StatefulWidget {
  const PinPad({
    required this.onDone,
    this.message,
    this.enabled = true,
    this.showHint = true,
    super.key,
  });

  static const length = 6;

  final Future<void> Function(String pin) onDone;

  /// Why the last PIN was refused.
  final String? message;
  final bool enabled;

  /// Below the digits: the demo's PIN, or what to do about a forgotten one.
  final bool showHint;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String _pin = '';
  bool _busy = false;

  bool get _enabled => widget.enabled && !_busy;

  Future<void> _add(String digit) async {
    if (!_enabled || _pin.length == PinPad.length) return;
    setState(() => _pin += digit);
    if (_pin.length < PinPad.length) return;
    setState(() => _busy = true);
    await widget.onDone(_pin);
    if (mounted) {
      setState(() {
        _pin = '';
        _busy = false;
      });
    }
  }

  void _delete() {
    if (_enabled && _pin.isNotEmpty) setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _delete();
    } else if (event.character case final digit? when RegExp(r'^[0-9]$').hasMatch(digit)) {
      _add(digit);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final c = context.colors;
    Widget digit(String value) => _Key(
      onPressed: _enabled ? () => _add(value) : null,
      child: Text(
        value,
        style: context.text.titleLarge!.money.copyWith(color: _enabled ? null : c.mutedText),
      ),
    );
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Column(
        spacing: 16,
        children: [
          Semantics(
            liveRegion: true,
            label: t.pinDigits(_pin.length),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 14,
              children: [
                for (var i = 0; i < PinPad.length; i++)
                  Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _pin.length ? c.primary : null,
                      border: Border.all(
                        color: i < _pin.length ? c.primary : c.controlBorder,
                        width: 2,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (widget.showHint)
            Consumer(
              builder: (context, ref, _) {
                final demo = ref.watch(sandboxProvider.select((s) => s.value?.demoPin ?? true));
                return Text(
                  demo ? t.demoPin : t.forgotPin,
                  textAlign: TextAlign.center,
                  style: context.text.bodySmall!.copyWith(color: c.mutedText),
                );
              },
            ),
          if (widget.message case final message?)
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: context.text.bodyMedium!.copyWith(color: c.error),
              ),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Column(
              spacing: 8,
              children: [
                for (final row in const ['123', '456', '789'])
                  Row(spacing: 8, children: [for (final value in row.split('')) digit(value)]),
                Row(
                  spacing: 8,
                  children: [
                    const Expanded(child: SizedBox()),
                    digit('0'),
                    _Key(
                      onPressed: _enabled && _pin.isNotEmpty ? _delete : null,
                      child: Icon(Icons.backspace_outlined, semanticLabel: t.deleteDigit),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.onPressed, required this.child});

  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => Expanded(
    child: OutlinedButton(
      onPressed: onPressed,
      style: const ButtonStyle(
        padding: WidgetStatePropertyAll(EdgeInsets.zero),
        minimumSize: WidgetStatePropertyAll(Size(44, 56)),
      ),
      child: child,
    ),
  );
}
