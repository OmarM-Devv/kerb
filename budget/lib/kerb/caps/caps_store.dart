// Kerb: persistence for category caps and the record of alerts already sent.

import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/payday_store.dart';

class CapsStore {
  CapsStore([KerbStore? store]) : _store = store;

  final KerbStore? _store;
  KerbStore get store => _store ?? KerbStore.instance;

  static const String capsKey = "caps.list";
  static const String ledgerKey = "caps.alertsSent";

  Future<List<CategoryCap>> loadCaps() async {
    final Map<String, dynamic>? json = await store.getJson(capsKey);
    final dynamic list = json?["caps"];
    if (list is! List) return [];
    final List<CategoryCap> caps = [];
    for (final dynamic item in list) {
      final CategoryCap? cap = CategoryCap.fromJson(item);
      if (cap != null) caps.add(cap);
    }
    return caps;
  }

  Future<void> saveCaps(List<CategoryCap> caps) async {
    await store.setJson(capsKey, {
      "caps": [for (final CategoryCap c in caps) c.toJson()]
    });
    kerbBudgetSettingsChanged.value++;
  }

  /// Adds or replaces the cap for [cap.categoryPk].
  Future<void> setCap(CategoryCap cap) async {
    final List<CategoryCap> caps = await loadCaps();
    caps.removeWhere((c) => c.categoryPk == cap.categoryPk);
    caps.add(cap);
    await saveCaps(caps);
  }

  Future<void> removeCap(String categoryPk) async {
    final List<CategoryCap> caps = await loadCaps();
    caps.removeWhere((c) => c.categoryPk == categoryPk);
    await saveCaps(caps);
  }

  Future<CapAlertLedger> loadLedger() async =>
      CapAlertLedger.fromJson(await store.getJson(ledgerKey));

  Future<void> saveLedger(CapAlertLedger ledger) =>
      store.setJson(ledgerKey, ledger.toJson());
}
