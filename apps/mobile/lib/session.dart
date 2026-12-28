import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'store.dart';

enum SessionProblem { unconfigured, offline, rateLimited, failed }

class SessionException implements Exception {
  const SessionException(this.problem);

  final SessionProblem problem;
}

/// The few calls that signing in needs. Each throws a [SessionException] on
/// failure.
abstract interface class SessionBackend {
  bool get hasSession;

  Future<void> signInAnonymously();

  /// The user's ID, or null when the session no longer belongs to a user.
  Future<String?> whoami();

  /// Forgets the session on this device only.
  Future<void> forget();
}

/// Reuses the saved session, or signs in anonymously. Demo users are deleted
/// with their sandbox, so a saved session can outlive its user. In that case,
/// start again once.
Future<String> connect(SessionBackend backend) async {
  final returning = backend.hasSession;
  if (!returning) await backend.signInAnonymously();

  var userId = await backend.whoami();
  if (userId == null && returning) {
    await backend.forget();
    await backend.signInAnonymously();
    userId = await backend.whoami();
  }
  return userId ?? (throw const SessionException(.failed));
}

const _url = String.fromEnvironment('SUPABASE_URL');
const _publishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

/// Null when the app was built without a server address.
final sessionBackendProvider = Provider<SessionBackend?>(
  (ref) =>
      _url.isEmpty || _publishableKey.isEmpty ? null : _SupabaseBackend(Supabase.instance.client),
);

/// The signed-in user's ID. Signs in the first time it is read. Riverpod's own
/// retry is off, so a full rate limit is not made worse.
final sessionProvider = FutureProvider<String>((ref) {
  final backend = ref.watch(sessionBackendProvider);
  if (backend == null) throw const SessionException(.unconfigured);
  return connect(backend);
}, retry: (_, _) => null);

/// Opens the saved session. Does nothing without a server address.
Future<void> initializeSupabase() async {
  if (_url.isEmpty || _publishableKey.isEmpty) return;
  await Supabase.initialize(
    url: _url,
    publishableKey: _publishableKey,
    postgrestOptions: const PostgrestClientOptions(schema: 'api'),
    authOptions: FlutterAuthClientOptions(
      // Visitors sign in anonymously, so no link ever carries a session.
      detectSessionInUri: false,
      // A browser has no secure storage, so the web keeps the default.
      localStorage: kIsWeb ? null : const SecureSessionStorage(),
    ),
  );
}

/// Keeps the session in the device's encrypted storage.
class SecureSessionStorage extends LocalStorage {
  const SecureSessionStorage([this._storage = deviceStorage]);

  static const _key = 'session';
  final FlutterSecureStorage _storage;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() => _storage.containsKey(key: _key);

  @override
  Future<String?> accessToken() => _storage.read(key: _key);

  @override
  Future<void> persistSession(String persistSessionString) =>
      _storage.write(key: _key, value: persistSessionString);

  @override
  Future<void> removePersistedSession() => _storage.delete(key: _key);
}

class _SupabaseBackend implements SessionBackend {
  const _SupabaseBackend(this._client);

  final SupabaseClient _client;

  @override
  bool get hasSession => _client.auth.currentSession != null;

  @override
  Future<void> signInAnonymously() => _guard(() => _client.auth.signInAnonymously());

  @override
  Future<String?> whoami() => _guard(() async {
    try {
      final rows = await _client.rpc<List<dynamic>>('whoami');
      return rows.isEmpty ? null : (rows.first as Map<String, dynamic>)['user_id'] as String;
    } on PostgrestException catch (error) {
      // The server does not accept this session, so it has no user.
      if (error.code == '401' || (error.code?.startsWith('PGRST30') ?? false)) return null;
      rethrow;
    }
  });

  @override
  Future<void> forget() => _guard(() => _client.auth.signOut(scope: SignOutScope.local));

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on AuthRetryableFetchException {
      throw const SessionException(.offline);
    } on AuthException catch (error) {
      throw SessionException(error.statusCode == '429' ? .rateLimited : .failed);
    } on PostgrestException {
      throw const SessionException(.failed);
    } on Exception {
      // Anything else here is the network client giving up.
      throw const SessionException(.offline);
    }
  }
}
