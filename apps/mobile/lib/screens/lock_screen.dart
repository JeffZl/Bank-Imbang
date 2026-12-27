import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../l10n/l10n.dart';
import '../lock.dart';
import '../messages.dart';
import '../theme/theme.dart';
import '../widgets/brand.dart';
import '../widgets/pin_pad.dart';

/// Covers the whole app after five minutes away.
class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  Json? _refusal;

  Future<void> _unlock(String pin) async {
    final reply = await ref.read(lockProvider.notifier).unlock(pin);
    if (mounted) setState(() => _refusal = reply['code'] == 'ok' ? null : reply);
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              spacing: 16,
              children: [
                const BrandMark(size: 40),
                const SimulationLabel(),
                Semantics(header: true, child: Text(t.lockTitle, style: context.text.titleLarge)),
                Text(
                  online ? t.lockBody : t.lockOffline,
                  textAlign: TextAlign.center,
                  style: context.text.bodyMedium!.copyWith(
                    color: online ? context.colors.mutedText : context.colors.waiting,
                  ),
                ),
                PinPad(
                  onDone: _unlock,
                  enabled: online,
                  message: switch (_refusal) {
                    final refusal? when online => replyMessage(context, refusal),
                    _ => null,
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
