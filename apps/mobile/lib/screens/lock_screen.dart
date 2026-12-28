import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../l10n/l10n.dart';
import '../lock.dart';
import '../messages.dart';
import '../quick_unlock.dart';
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

  /// The phone's window opens by itself once, then only with the button.
  bool _asked = false;
  bool _busy = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // It cannot open before the app is in front again.
    _lifecycle = AppLifecycleListener(onResume: _askOnce);
    ref.listenManual(quickUnlockProvider, (_, _) => _askOnce(), fireImmediately: true);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _askOnce() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (_asked || (state != null && state != .resumed)) return;
    if (ref.read(quickUnlockProvider).value == null || !ref.read(onlineProvider)) return;
    _asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _quickUnlock());
  }

  Future<void> _unlock(String pin) async {
    final reply = await ref.read(lockProvider.notifier).unlock(pin);
    if (mounted) setState(() => _refusal = reply['code'] == 'ok' ? null : reply);
  }

  Future<void> _quickUnlock() async {
    final key = ref.read(quickUnlockProvider).value;
    if (!mounted || _busy || key == null) return;
    setState(() => _busy = true);
    final confirmed = await ref.read(biometricsProvider).confirm(L10n.of(context));
    if (!mounted) return;
    Json? reply;
    if (confirmed) {
      reply = await ref.read(lockProvider.notifier).quickUnlock(key);
      if (!mounted) return;
      // A new PIN, or this device was signed out.
      if (reply['code'] == 'quick_unlock_off') {
        await ref.read(quickUnlockProvider.notifier).forget();
      }
      if (!mounted) return;
    }
    setState(() {
      _busy = false;
      _refusal = reply == null || reply['code'] == 'ok' ? null : reply;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    final quick = ref.watch(quickUnlockProvider).value != null;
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
                if (quick)
                  OutlinedButton.icon(
                    onPressed: online && !_busy ? _quickUnlock : null,
                    icon: const Icon(Icons.fingerprint),
                    label: Text(t.quickUnlockOpen),
                  ),
                PinPad(
                  onDone: _unlock,
                  enabled: online && !_busy,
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
