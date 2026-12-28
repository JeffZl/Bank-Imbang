import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'bank_data.dart';
import 'sandbox.dart';
import 'store.dart';

/// What a request does. Each has its own words, never its own way of sending.
enum MoneyAction {
  transfer,
  schedule,
  bill,
  topUp,
  purchase,
  goalIn,
  goalOut,
  goalClose,
  depositOpen,
  depositOut,
  loanApply,
  loanPay,
  loanPayoff,
}

/// A request that moves money, or will. It was sent, or may have been.
class MoneyRequest {
  const MoneyRequest({
    required this.key,
    required this.action,
    required this.amount,
    required this.name,
    this.function = '',
    this.args = const {},
  });

  /// What was saved is only asked about, never sent again, so it does not say
  /// how to send it.
  MoneyRequest.fromJson(Json json)
    : key = json['key'] as String,
      action = MoneyAction.values.asNameMap()[json['action']] ?? .transfer,
      amount = json['amount'] as int,
      name = json['name'] as String,
      function = '',
      args = const {};

  /// The idempotency key. Stays the same until the server gives a final answer.
  final String key;
  final MoneyAction action;
  final int amount;

  /// Who receives the money, or the name of the goal.
  final String name;

  /// The server's function, and what it needs besides the key and the PIN.
  final String function;
  final Json args;

  Json toJson() => {'key': key, 'action': action.name, 'amount': amount, 'name': name};
}

/// A random version 4 UUID.
String newRequestKey() {
  final random = Random.secure();
  final hex = [
    for (var i = 0; i < 16; i++)
      switch (i) {
        6 => 0x40 | random.nextInt(16),
        8 => 0x80 | random.nextInt(64),
        _ => random.nextInt(256),
      }.toRadixString(16).padLeft(2, '0'),
  ].join();
  return [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20),
  ].join('-');
}

class TransferState {
  const TransferState({this.pending, this.sending = false, this.request, this.result});

  /// Sent, but without a final answer. No other request may start.
  final MoneyRequest? pending;

  /// Still waiting for the first answer.
  final bool sending;

  /// The last finished request and the server's answer to it.
  final MoneyRequest? request;
  final Json? result;

  /// Nobody knows yet whether the money moved.
  bool get unknown => pending != null && !sending;
}

final transferProvider = AsyncNotifierProvider<TransferNotifier, TransferState>(
  TransferNotifier.new,
);

/// Sends everything that moves money, so that a lost connection can never send
/// it twice.
///
/// The key is saved on the device before anything is sent. When no answer comes,
/// the server is asked to settle that key: it either tells what happened or
/// makes sure that nothing ever will. Only then can another request start.
class TransferNotifier extends AsyncNotifier<TransferState> {
  static const _saved = 'pending';
  static const _retryAfter = Duration(seconds: 5);

  String? _channel;
  Timer? _timer;
  bool _settling = false;

  @override
  Future<TransferState> build() async {
    ref.onDispose(() => _timer?.cancel());
    // Only a different bank or person starts this over, not every refresh.
    _channel = await ref.watch(sandboxProvider.selectAsync((s) => s?.channel));
    final saved = await _readSaved();
    if (saved == null) return const TransferState();
    // The app was closed before the answer came.
    _timer = Timer(Duration.zero, settle);
    return TransferState(pending: MoneyRequest.fromJson(saved));
  }

  /// Returns the server's answer, or the code "unknown".
  Future<Json> send(MoneyRequest request, [String? pin]) async {
    final channel = _channel;
    if (state.value == null || channel == null) return const {'code': 'failed'};
    if (state.value!.pending != null) return const {'code': 'unknown'};
    state = AsyncData(TransferState(pending: request, sending: true));
    try {
      // First on the device, then to the server. Never the other way round.
      await _writeSaved(channel, request);
    } on Object {
      state = const AsyncData(TransferState());
      return const {'code': 'failed'};
    }
    try {
      final reply = await ref.read(bankProvider).call(request.function, {
        'p_key': request.key,
        ...request.args,
        'p_pin': ?pin,
      });
      await _finish(channel, request, reply);
      return reply;
    } on ApiException {
      if (ref.mounted && channel == _channel) {
        state = AsyncData(TransferState(pending: request));
        _timer = Timer(const Duration(seconds: 1), settle);
      }
      return const {'code': 'unknown'};
    }
  }

  /// Asks for the final answer to the pending transfer. Keeps trying.
  Future<void> settle() async {
    final channel = _channel;
    final request = state.value?.pending;
    if (channel == null || request == null || state.value!.sending || _settling) return;
    _settling = true;
    _timer?.cancel();
    try {
      final reply = await ref.read(bankProvider).call('settle_transfer', {'p_key': request.key});
      await _finish(channel, request, reply);
    } on ApiException {
      if (ref.mounted && channel == _channel) _timer = Timer(_retryAfter, settle);
    } finally {
      _settling = false;
    }
  }

  /// The visitor has seen the result.
  void dismiss() {
    if (state.value?.result != null) state = const AsyncData(TransferState());
  }

  Future<void> _finish(String channel, MoneyRequest request, Json reply) async {
    try {
      await _writeSaved(channel, null);
    } on Object {
      // The answer is known, so show it. What stays saved is settled at the
      // next start, and the server then repeats this same answer.
    }
    // Meanwhile this may have become another bank or person. The answer is not
    // theirs.
    if (!ref.mounted || channel != _channel) return;
    // Not a result: the PIN can be entered again with the same key. And without
    // its sandbox, the transfer no longer exists.
    const noResult = {'wrong_pin', 'pin_locked', 'no_sandbox', 'no_person'};
    state = AsyncData(
      noResult.contains(reply['code'])
          ? const TransferState()
          : TransferState(request: request, result: reply),
    );
    refreshBankData(ref);
  }

  // One entry per person, so switching between Budi and Sari loses nothing.
  // Entries from earlier sandboxes are dropped, because their bank is gone.
  Future<Json?> _readSaved() async =>
      (await ref.read(storeProvider).readJson(_saved))?[_channel] as Json?;

  Future<void> _writeSaved(String channel, MoneyRequest? request) async {
    final store = ref.read(storeProvider);
    final bank = channel.split(':customer:').first;
    final all = await store.readJson(_saved) ?? {};
    all
      ..removeWhere((saved, _) => saved == channel || !saved.startsWith('$bank:'))
      ..addAll({channel: ?request?.toJson()});
    await store.writeJson(_saved, all);
  }
}
