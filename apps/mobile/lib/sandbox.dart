import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'session.dart';
import 'store.dart';

typedef Person = ({int id, String name});

/// The visitor's copy of the bank, and who they are in it.
class Sandbox {
  Sandbox.fromJson(Json json)
    : customers = [for (final c in json['customers'] as List) _person(c as Json)],
      person = switch (json['person']) {
        {'kind': 'customer', 'id': final int id, 'name': final String name} => (id: id, name: name),
        _ => null,
      },
      demoPin = (json['person'] as Json?)?['demoPin'] as bool? ?? true,
      quickUnlock = (json['person'] as Json?)?['quickUnlock'] as bool? ?? false,
      channel = json['channel'] as String?,
      expiresAt = DateTime.parse(json['expiresAt'] as String);

  /// The people a visitor can be.
  final List<Person> customers;

  /// Null until a customer is chosen.
  final Person? person;

  /// Whether the PIN is still the one that the demo shows on screen.
  final bool demoPin;

  /// Whether the bank accepts this device's key instead of the PIN to open the app.
  final bool quickUnlock;

  /// Names the bank and the customer. Different for every sandbox and person.
  final String? channel;
  final DateTime expiresAt;

  static Person _person(Json json) => (id: json['id'] as int, name: json['name'] as String);
}

/// Null when the visitor has no sandbox.
final sandboxProvider = AsyncNotifierProvider<SandboxNotifier, Sandbox?>(SandboxNotifier.new);

class SandboxNotifier extends AsyncNotifier<Sandbox?> {
  static const _saved = 'sandbox';

  @override
  Future<Sandbox?> build() async {
    final store = ref.watch(storeProvider);
    final session = ref.watch(sessionProvider.future);
    try {
      await session;
      final reply = await ref.read(bankProvider).call('session_state');
      if (reply['code'] != 'ok') {
        await store.delete(_saved);
        return null;
      }
      await store.writeJson(_saved, reply);
      return Sandbox.fromJson(reply);
    } on Exception catch (error) {
      final offline = switch (error) {
        SessionException(problem: .offline) || ApiException(problem: .offline) => true,
        _ => false,
      };
      if (!offline) rethrow;
      if (ref.mounted) ref.read(onlineProvider.notifier).report(online: false);
      final saved = await store.readJson(_saved);
      if (saved == null) rethrow;
      return Sandbox.fromJson(saved);
    }
  }

  /// Each of these returns the server's answer. "offline" and "failed" are
  /// added for when there is none.
  Future<Json> start() => _change('start_sandbox');
  Future<Json> join(String code) => _change('join_sandbox', {'p_demo_code': code});
  Future<Json> choose(Person person) =>
      _change('choose_person', {'p_kind': 'customer', 'p_id': person.id});

  /// Opens an account for an invented person and becomes that person.
  Future<Json> openAccount(int seed) => _change('open_own_account', {'p_seed': seed});

  Future<Json> _change(String function, [Json args = const {}]) async {
    try {
      final reply = await ref.read(bankProvider).call(function, args);
      if (reply['code'] == 'ok' && ref.mounted) {
        ref.invalidateSelf();
        await future;
      }
      return reply;
    } on ApiException catch (error) {
      return {'code': error.problem.name};
    }
  }
}
