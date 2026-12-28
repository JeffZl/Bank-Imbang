import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth_darwin/local_auth_darwin.dart';

import 'api.dart';
import 'l10n/l10n.dart';
import 'sandbox.dart';
import 'store.dart';

/// The phone's own check of a finger or face. Nothing about either leaves it.
abstract interface class Biometrics {
  /// Whether the phone knows a finger or face to compare with.
  Future<bool> ready();

  /// False when it did not match or the customer closed the window.
  Future<bool> confirm(L10n t);
}

class PhoneBiometrics implements Biometrics {
  final _auth = LocalAuthentication();

  @override
  Future<bool> ready() async {
    final phone =
        !kIsWeb &&
        const {TargetPlatform.android, TargetPlatform.iOS}.contains(defaultTargetPlatform);
    if (!phone) return false;
    try {
      return (await _auth.getAvailableBiometrics()).isNotEmpty;
    } on Exception {
      return false;
    }
  }

  @override
  Future<bool> confirm(L10n t) async {
    try {
      return await _auth.authenticate(
        localizedReason: t.quickUnlockReason,
        // Never the phone's own PIN: other people may know that one.
        biometricOnly: true,
        authMessages: [
          AndroidAuthMessages(
            signInTitle: t.appName,
            signInHint: t.quickUnlockHint,
            cancelButton: t.quickUnlockUsePin,
          ),
          const IOSAuthMessages(localizedFallbackTitle: ''),
        ],
      );
    } on LocalAuthException catch (error) {
      debugPrint('biometrics: ${error.code.name}');
      return false;
    }
  }
}

final biometricsProvider = Provider<Biometrics>((ref) => PhoneBiometrics());
final biometricsReadyProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(biometricsProvider).ready(),
);

/// The key that opens the app for the person in it, or null while this is off.
/// The bank gives it once, after the PIN, and it opens the app and nothing else.
final quickUnlockProvider = AsyncNotifierProvider<QuickUnlockNotifier, String?>(
  QuickUnlockNotifier.new,
);

class QuickUnlockNotifier extends AsyncNotifier<String?> {
  static const _saved = 'quick_unlock';

  @override
  Future<String?> build() async {
    final (channel, on) = ref.watch(
      sandboxProvider.select((s) => (s.value?.channel, s.value?.quickUnlock ?? false)),
    );
    if (channel == null || !on) return null;
    final entry = await ref.read(storeProvider).readJson(_saved);
    // Never another person's key.
    return entry?['channel'] == channel ? entry!['key'] as String : null;
  }

  /// Returns the server's answer.
  Future<Json> turnOn(String pin) async {
    final channel = ref.read(sandboxProvider).value?.channel;
    final reply = await _call('enable_quick_unlock', {'p_pin': pin});
    if (reply['code'] == 'ok') {
      await ref.read(storeProvider).writeJson(_saved, {'channel': channel, 'key': reply['key']});
      await _reload();
    }
    return reply;
  }

  Future<Json> turnOff() async {
    final reply = await _call('disable_quick_unlock');
    if (reply['code'] == 'ok') await forget();
    return reply;
  }

  /// After the bank refused the key.
  Future<void> forget() async {
    await ref.read(storeProvider).delete(_saved);
    await _reload();
  }

  Future<void> _reload() async {
    if (!ref.mounted) return;
    ref
      ..invalidate(sandboxProvider)
      ..invalidateSelf();
    try {
      await ref.read(sandboxProvider.future);
      await future;
    } on Exception {
      // The screens show a missing connection themselves.
    }
  }

  Future<Json> _call(String function, [Json args = const {}]) async {
    try {
      return await ref.read(bankProvider).call(function, args);
    } on ApiException catch (error) {
      return {'code': error.problem.name};
    }
  }
}
