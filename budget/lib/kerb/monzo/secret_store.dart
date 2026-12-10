// Kerb: where Monzo secrets live.
//
// The Monzo client id and secret, access and refresh tokens, token expiry,
// user id and chosen account id are kept ONLY in the iOS Keychain (via
// flutter_secure_storage), with accessibility "first unlock, this device
// only": readable after the first unlock following a reboot (so background
// resume can sync) and never synced to iCloud Keychain or restored onto
// another device from a backup.
//
// Nothing in this file (or anywhere in Kerb) may log these values.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keys used for Monzo secrets. All start with "kerb.monzo.".
class MonzoSecretKeys {
  static const String clientId = "kerb.monzo.client_id";
  static const String clientSecret = "kerb.monzo.client_secret";
  static const String accessToken = "kerb.monzo.access_token";
  static const String refreshToken = "kerb.monzo.refresh_token";

  /// Access token expiry, ISO-8601 UTC.
  static const String expiresAt = "kerb.monzo.expires_at";
  static const String userId = "kerb.monzo.user_id";
  static const String accountId = "kerb.monzo.account_id";

  /// Random OAuth `state` for the login in progress.
  static const String oauthState = "kerb.monzo.oauth_state";

  static const List<String> tokenKeys = [
    accessToken,
    refreshToken,
    expiresAt,
    userId,
    accountId,
    oauthState,
  ];

  static const List<String> all = [clientId, clientSecret, ...tokenKeys];
}

/// Minimal secret storage. Writing null removes the value.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);

  Future<void> removeAll(Iterable<String> keys) async {
    for (final String key in keys) {
      await write(key, null);
    }
  }
}

/// iOS Keychain (Android: encrypted shared preferences) backed store.
class KeychainSecretStore extends SecretStore {
  KeychainSecretStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock_this_device,
                synchronizable: false,
              ),
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  /// flutter_secure_storage removes the entry when value is null.
  @override
  Future<void> write(String key, String? value) =>
      _storage.write(key: key, value: value);
}

/// In-memory store for tests.
class InMemorySecretStore extends SecretStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}
