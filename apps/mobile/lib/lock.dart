import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'sandbox.dart';
import 'store.dart';

final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Whether the app asks for the PIN before showing anything.
final lockProvider = AsyncNotifierProvider<LockNotifier, bool>(LockNotifier.new);

class LockNotifier extends AsyncNotifier<bool> {
  static const after = Duration(minutes: 5);
  static const _saved = 'left_at';

  DateTime? _leftAt;

  @override
  Future<bool> build() async {
    final listener = AppLifecycleListener(onHide: _leave, onShow: _return);
    ref.onDispose(listener.dispose);
    // Closing the app does not avoid the lock.
    final saved = await ref.read(storeProvider).read(_saved);
    return saved != null && _tooLong(DateTime.tryParse(saved));
  }

  bool _tooLong(DateTime? leftAt) {
    if (leftAt == null) return true;
    final away = ref.read(clockProvider)().difference(leftAt);
    // A clock that was turned back must not keep the app open.
    return away.isNegative || away >= after;
  }

  void _leave() {
    // While locked, the first moment counts.
    if (state.value ?? true) return;
    _leftAt = ref.read(clockProvider)();
    ref.read(storeProvider).write(_saved, _leftAt!.toIso8601String());
  }

  void _return() {
    final leftAt = _leftAt;
    if (leftAt == null) return;
    _leftAt = null;
    if (_tooLong(leftAt)) {
      state = const AsyncData(true);
    } else {
      ref.read(storeProvider).delete(_saved);
    }
    // Something may have changed in the meantime.
    ref.invalidate(sandboxProvider);
  }

  /// Opens without a PIN, for when there is nothing to protect.
  void release() {
    if (!ref.mounted || state.value != true) return;
    ref.read(storeProvider).delete(_saved);
    state = const AsyncData(false);
  }

  /// Returns the server's answer. Only the server can check a PIN, so the app
  /// stays locked without a connection.
  Future<Json> unlock(String pin) => _open('check_pin', {'p_pin': pin});

  /// With this device's key, after the phone recognized the finger or face.
  Future<Json> quickUnlock(String key) => _open('quick_unlock', {'p_key': key});

  Future<Json> _open(String function, Json args) async {
    try {
      final reply = await ref.read(bankProvider).call(function, args);
      // Without a sandbox there is nothing left to protect.
      if (const {'ok', 'no_sandbox', 'no_person'}.contains(reply['code'])) {
        await ref.read(storeProvider).delete(_saved);
        if (ref.mounted) state = const AsyncData(false);
      }
      return reply;
    } on ApiException catch (error) {
      return {'code': error.problem.name};
    }
  }
}
