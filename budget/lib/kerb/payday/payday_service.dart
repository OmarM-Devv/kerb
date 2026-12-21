// Kerb: loads the payday settings and current transactions and returns
// today's safe-to-spend figures. Used by the Apple Pay snackbar.

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/savings/reserve.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';

/// Null when payday isn't set up yet.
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
  final held = await readReserve(
      store ?? KerbStore.instance, budgetPayPeriod(settings, list, at));
  return computeSafeToSpend(settings, list, at,
      heldPence: held,
      balance: await LastBalance.load(store ?? KerbStore.instance, at));
}
