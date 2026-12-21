// Kerb: the commitments he typed in (KerbStore, on the phone only).

import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/payday_store.dart';

class BillsStore {
  BillsStore([KerbStore? store]) : _store = store;

  final KerbStore? _store;
  KerbStore get store => _store ?? KerbStore.instance;

  static const String key = "bills.list";

  Future<List<Bill>> load() async {
    final dynamic list = (await store.getJson(key))?["bills"];
    if (list is! List) return [];
    return list.map(Bill.fromJson).whereType<Bill>().toList();
  }

  Future<void> _save(List<Bill> bills) async {
    await store.setJson(key, {
      "bills": [for (final Bill b in bills) b.toJson()]
    });
    kerbBudgetSettingsChanged.value++;
  }

  /// Adds [bill], or replaces the one with the same id.
  Future<void> put(Bill bill) async {
    final List<Bill> bills = await load();
    final int i = bills.indexWhere((b) => b.id == bill.id);
    i < 0 ? bills.add(bill) : bills[i] = bill;
    await _save(bills);
  }

  Future<void> remove(String id) async =>
      _save((await load())..removeWhere((b) => b.id == id));
}
