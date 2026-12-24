// Kerb: small key/value store for Kerb's own (non-secret) settings and state.
//
// Secrets (Monzo client secret, access/refresh tokens) must NEVER go here:
// they live in the iOS Keychain via SecretStore (lib/kerb/monzo/secret_store.dart).
//
// Everything Kerb keeps here is namespaced with the "kerb." prefix and stored
// as JSON strings in SharedPreferences, so it stays out of Cashew's own
// settings map. kerb_backup.dart copies it into Cashew's backup file.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

abstract class KerbStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String? value);

  /// Everything stored, by key (without the prefix).
  Future<Map<String, String>> readAll();

  Future<Map<String, dynamic>?> getJson(String key) async {
    final String? raw = await getString(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final dynamic decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> setJson(String key, Map<String, dynamic>? value) =>
      setString(key, value == null ? null : jsonEncode(value));

  /// The store used by the running app. Tests replace it with
  /// [InMemoryKerbStore].
  static KerbStore instance = SharedPrefsKerbStore();
}

class SharedPrefsKerbStore extends KerbStore {
  static const String prefix = "kerb.";

  @override
  Future<String?> getString(String key) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(prefix + key);
  }

  @override
  Future<void> setString(String key, String? value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(prefix + key);
    } else {
      await prefs.setString(prefix + key, value);
    }
  }

  @override
  Future<Map<String, String>> readAll() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return {
      for (final String key in prefs.getKeys())
        if (key.startsWith(prefix) && prefs.get(key) is String)
          key.substring(prefix.length): prefs.getString(key)!
    };
  }
}

class InMemoryKerbStore extends KerbStore {
  final Map<String, String> values = {};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<Map<String, String>> readAll() async => {...values};
}
