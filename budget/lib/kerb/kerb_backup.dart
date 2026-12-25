// Kerb: carries Kerb's own state (KerbStore) inside Cashew's backup file.
//
// Cashew's backup is a copy of db.sqlite, and its own settings travel as row
// 0 of the settings table. Kerb's go in row [kerbSettingsPk] as JSON, so the
// Monzo import map always matches the transactions it was saved with. Cashew
// and older Kerb builds only read row 0 and ignore it.
//
// Monzo tokens and secrets are in the Keychain, never in KerbStore, so they
// can't end up here; [_secretKey] is a second guard.
//
// Pure Dart apart from KerbStore; the database part is kerb_backup_app.dart.

import 'dart:convert';

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/payday/last_balance.dart';

const int kerbSettingsPk = 1;

const String _pendingKey = "restore.pending";

const String _withoutStateKey = "restore.withoutState";

/// Apple Pay taps that arrived between restoring and reopening Kerb.
const String deferredTapsKey = "applePay.deferred";

/// Only true of this phone right now: neither saved nor overwritten.
const Set<String> _deviceOnly = {
  _pendingKey,
  _withoutStateKey,
  deferredTapsKey,
  LastBalance.storeKey,
};

final RegExp _secretKey =
    RegExp("secret|token|password", caseSensitive: false);

bool _travels(String key) =>
    !_deviceOnly.contains(key) && !_secretKey.hasMatch(key);

/// A backup is waiting to replace the database on the next launch: anything
/// saved now would be lost, so Kerb neither syncs nor logs.
Future<bool> kerbRestorePending(KerbStore store) async =>
    await store.getString(_pendingKey) != null;

Future<void> kerbMarkRestorePending(KerbStore store) =>
    store.setString(_pendingKey, "1");

Future<void> kerbClearRestorePending(KerbStore store) =>
    store.setString(_pendingKey, null);

/// The restored backup had no Kerb data, so what Kerb remembers about Monzo
/// payments describes another database. Cleared once sync has checked it.
Future<bool> kerbRestoredWithoutState(KerbStore store) async =>
    await store.getString(_withoutStateKey) != null;

Future<void> kerbMarkRestoredWithoutState(KerbStore store) =>
    store.setString(_withoutStateKey, "1");

Future<void> kerbForgetRestoredWithoutState(KerbStore store) async {
  if (await kerbRestoredWithoutState(store)) {
    await store.setString(_withoutStateKey, null);
  }
}

Future<String> encodeKerbState(KerbStore store) async {
  final InMemoryKerbStore copy = InMemoryKerbStore();
  (await store.readAll()).forEach((k, v) {
    if (_travels(k)) copy.values[k] = v;
  });
  // Has the last digits of the account number. The next sync sets it again.
  final Map<String, dynamic>? state =
      await copy.getJson(MonzoSyncState.storeKey);
  if (state?.remove("accountLabel") != null) {
    await copy.setJson(MonzoSyncState.storeKey, state);
  }
  return jsonEncode({"kerb": 1, "values": copy.values});
}

/// Replaces Kerb's state with what [json] holds. Returns false, changing
/// nothing, when there is none (a backup from an older build): sync then
/// works out which payments the restored database already has.
Future<bool> applyKerbState(KerbStore store, String? json) async {
  final Map<String, String> saved = {};
  try {
    final dynamic values =
        ((json == null ? null : jsonDecode(json)) as Map?)?["values"];
    if (values is! Map) return false;
    values.forEach((k, v) {
      if (k is String && v is String && _travels(k)) saved[k] = v;
    });
  } catch (_) {
    return false;
  }

  // The Monzo login belongs to this phone's Keychain, not to the backup.
  const List<String> login = [
    "redirectUri",
    "accountLabel",
    "accountCreated",
    "approvedAt",
    "lastError",
  ];
  final Map<String, dynamic>? here = await store.getJson(MonzoSyncState.storeKey);
  final InMemoryKerbStore merged = InMemoryKerbStore()..values.addAll(saved);
  final Map<String, dynamic> state =
      await merged.getJson(MonzoSyncState.storeKey) ?? {};
  state.remove("lastError");
  if (here?["approvedAt"] != null) {
    for (final String key in login) {
      state.remove(key);
      if (here![key] != null) state[key] = here[key];
    }
  }
  await merged.setJson(MonzoSyncState.storeKey, state);

  for (final e in merged.values.entries) {
    await store.setString(e.key, e.value);
  }
  for (final String key in (await store.readAll()).keys) {
    if (_travels(key) && !merged.values.containsKey(key)) {
      await store.setString(key, null);
    }
  }
  return true;
}
