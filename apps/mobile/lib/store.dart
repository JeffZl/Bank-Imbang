import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// The device's encrypted storage. On an iPhone it would otherwise move along
/// with a backup.
const deviceStorage = FlutterSecureStorage(
  iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
);

/// What the app remembers between starts: the last known data, a transfer
/// without an answer, and when the app was left.
abstract interface class LocalStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

final storeProvider = Provider<LocalStore>((ref) => kIsWeb ? BrowserStore() : const SecureStore());

extension JsonStore on LocalStore {
  Future<Json?> readJson(String key) async {
    final text = await read(key);
    if (text == null) return null;
    try {
      return jsonDecode(text) as Json;
    } on Object {
      // Written by another version of the app.
      return null;
    }
  }

  Future<void> writeJson(String key, Json value) => write(key, jsonEncode(value));
}

/// The device's encrypted storage.
class SecureStore implements LocalStore {
  const SecureStore([this._storage = deviceStorage]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: 'bank.$key');

  @override
  Future<void> write(String key, String value) => _storage.write(key: 'bank.$key', value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: 'bank.$key');
}

/// A browser has no secure storage.
class BrowserStore implements LocalStore {
  final _storage = SharedPreferencesAsync();

  @override
  Future<String?> read(String key) => _storage.getString('bank.$key');

  @override
  Future<void> write(String key, String value) => _storage.setString('bank.$key', value);

  @override
  Future<void> delete(String key) => _storage.remove('bank.$key');
}
