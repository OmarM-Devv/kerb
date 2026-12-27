// Kerb: loads the payday settings and current transactions and returns
// today's safe-to-spend figures. Used by the Apple Pay snackbar.

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/savings/reserve.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';

/// Null when payday isn't set up yet, or Kerb hasn't worked out this pay
/// period's bills and savings: no figure is better than one without the rent.
Future<SafeToSpend?> loadSafeToSpend({
  KerbStore? store,
  required KerbTxnSource txns,
  DateTime? now,
}) async {
  final PaydaySettings? settings = await PaydayStore(store).load();
  if (settings == null || !settings.isConfigured) return null;
  final DateTime at = now ?? DateTime.now();
  final List<KerbTxn> list =
      await txns.getRange(budgetFetchRange(settings, at));
  final int? held = await readReserve(
      store ?? KerbStore.instance, budgetPayPeriod(settings, list, at));
  if (held == null) return null;
  // Without a balance, rent that left today must still not count as today's
  // spending.
  final notes = await readBalanceNotes(store ?? KerbStore.instance, at, at);
  return computeSafeToSpend(settings, list, at,
      heldPence: held,
      billsToday: notes.billsToday,
      carried: notes.carried,
      balance: await LastBalance.load(store ?? KerbStore.instance, at));
}
