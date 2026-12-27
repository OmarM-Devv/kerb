// Kerb: the commitments he typed in (KerbStore, on the phone only).

import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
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

  /// Like [load], but bills saved before Kerb noted when they were listed are
  /// chased from [today] on: older builds stopped asking about earlier ones,
  /// so they start as paid.
  Future<List<Bill>> loadTracked(DateTime today) async {
    final List<Bill> bills = await load();
    if (bills.every((b) => b.added != null)) return bills;
    final List<Bill> tracked = [
      for (final Bill b in bills) b.copyWith(added: b.added ?? dateOnly(today))
    ];
    await _write(tracked);
    return tracked;
  }

  Future<void> _write(List<Bill> bills) => store.setJson(key, {
        "bills": [for (final Bill b in bills) b.toJson()]
      });

  Future<void> _save(List<Bill> bills) async {
    await _write(bills);
    kerbBudgetSettingsChanged.value++;
  }

  /// Adds [bill], or replaces the one with the same id.
  Future<void> put(Bill bill) async {
    final List<Bill> bills = await load();
    final int i = bills.indexWhere((b) => b.id == bill.id);
    i < 0 ? bills.add(bill) : bills[i] = bill;
    await _save(bills);
  }

  /// Stops chasing these due dates. When he says a payment to [payee] was this
  /// bill, Kerb looks for that payee from now on.
  Future<void> markPaid(String id, Iterable<DateTime> dues,
          {String? payee}) async =>
      _save([
        for (final Bill b in await load())
          b.id == id
              ? b.copyWith(
                  dismissed: {...b.dismissed, ...dues.map(isoDate)},
                  keyword: payee)
              : b
      ]);

  /// Chases these due dates again, after a slip.
  Future<void> unmarkPaid(String id, Iterable<DateTime> dues) async => _save([
        for (final Bill b in await load())
          b.id == id
              ? b.copyWith(
                  dismissed: b.dismissed.difference({...dues.map(isoDate)}))
              : b
      ]);

  Future<void> remove(String id) async =>
      _save((await load())..removeWhere((b) => b.id == id));
}
