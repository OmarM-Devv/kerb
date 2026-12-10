// Kerb: persistence for the payday budget settings (KerbStore, non-secret).

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:flutter/foundation.dart';

/// Bumped whenever payday settings or caps are saved, so the home card and
/// the cap watcher reload without polling.
final ValueNotifier<int> kerbBudgetSettingsChanged = ValueNotifier<int>(0);

class PaydayStore {
  PaydayStore([KerbStore? store]) : _store = store;

  final KerbStore? _store;
  KerbStore get store => _store ?? KerbStore.instance;

  static const String key = "payday.settings";

  /// Null until Omar has saved settings at least once.
  Future<PaydaySettings?> load() async {
    final Map<String, dynamic>? json = await store.getJson(key);
    return json == null ? null : PaydaySettings.fromJson(json);
  }

  Future<void> save(PaydaySettings settings) async {
    await store.setJson(key, settings.toJson());
    kerbBudgetSettingsChanged.value++;
  }
}
