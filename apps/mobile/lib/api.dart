import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'sandbox.dart';
import 'session.dart';

typedef Json = Map<String, dynamic>;

/// "offline" also means that no answer came: the request may have arrived.
enum ApiProblem { offline, failed }

class ApiException implements Exception {
  const ApiException(this.problem);

  final ApiProblem problem;
}

/// The bank's server. Every function answers with a `code`.
abstract interface class BankServer {
  /// Throws an [ApiException] when there is no usable answer.
  Future<Json> call(String function, Json args);

  /// What changed, each time something does for the customer who owns [channel].
  /// Null when it is not known.
  Stream<String?> listen(String channel);
}

final bankServerProvider = Provider<BankServer>((ref) => _SupabaseServer(Supabase.instance.client));

class _SupabaseServer implements BankServer {
  const _SupabaseServer(this._client);

  final SupabaseClient _client;

  @override
  Future<Json> call(String function, Json args) async {
    try {
      return await _client.rpc<Json>(function, params: args).timeout(const Duration(seconds: 15));
    } on PostgrestException {
      throw const ApiException(.failed);
    } on Exception {
      // The network client gave up, or the time ran out.
      throw const ApiException(.offline);
    }
  }

  @override
  Stream<String?> listen(String channel) {
    late final RealtimeChannel subscription;
    var joined = false;
    final events = StreamController<String?>(onCancel: () => _client.removeChannel(subscription));
    subscription = _client
        .channel(channel, opts: const RealtimeChannelConfig(private: true))
        .onBroadcast(event: 'transfer', callback: (message) => events.add(_status(message)))
        .subscribe((status, _) {
          if (status != RealtimeSubscribeStatus.subscribed || events.isClosed) return;
          // Joining again means that something may have been missed.
          if (joined) events.add(null);
          joined = true;
        });
    return events.stream;
  }

  static String? _status(Json message) => switch (message) {
    {'payload': {'status': final String status}} || {'status': final String status} => status,
    _ => null,
  };
}

/// Whether the last call reached the server. While it did not, tries again
/// every few seconds.
final onlineProvider = NotifierProvider<OnlineNotifier, bool>(OnlineNotifier.new);

class OnlineNotifier extends Notifier<bool> {
  static const _retryEvery = Duration(seconds: 5);
  Timer? _timer;

  @override
  bool build() {
    ref.onDispose(() => _timer?.cancel());
    return true;
  }

  void report({required bool online}) {
    if (online == state) return;
    state = online;
    _timer?.cancel();
    _timer = online ? null : Timer.periodic(_retryEvery, (_) => _ping());
  }

  Future<void> _ping() async {
    try {
      await ref.read(bankServerProvider).call('session_state', const {});
    } on ApiException catch (error) {
      if (error.problem == .offline) return;
    }
    if (!ref.mounted || state) return;
    report(online: true);
    // Everything else watches these two, so all of it loads again.
    if (ref.read(sessionProvider).hasError) ref.invalidate(sessionProvider);
    ref.invalidate(sandboxProvider);
  }
}

final bankProvider = Provider<Bank>(Bank.new);

/// Calls the server and keeps track of the connection and the sandbox.
class Bank {
  const Bank(this._ref);

  final Ref _ref;

  Future<Json> call(String function, [Json args = const {}]) async {
    try {
      final reply = await _ref.read(bankServerProvider).call(function, args);
      if (_ref.mounted) {
        _ref.read(onlineProvider.notifier).report(online: true);
        // The sandbox ended, or another device changed the person.
        const ended = {'no_sandbox', 'no_person'};
        if (function != 'session_state' && ended.contains(reply['code'])) {
          _ref.invalidate(sandboxProvider);
        }
      }
      return reply;
    } on ApiException catch (error) {
      if (_ref.mounted) {
        _ref.read(onlineProvider.notifier).report(online: error.problem != .offline);
      }
      rethrow;
    }
  }
}
