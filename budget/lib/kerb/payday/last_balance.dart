// Kerb: the Monzo balance (excluding pots) from the last sync, so safe to
// spend can never be more than the money actually in the account.
// Local only (KerbStore); never logged.

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/savings/reserve.dart';

class LastBalance {
  const LastBalance(
      {required this.pence, required this.at, this.plannedSavings = 0});

  /// Current account balance, without pots, in pence.
  final int pence;

  /// When Monzo reported it.
  final DateTime at;

  /// How much of the money held back is planned savings, in pence. It may
  /// already be in a pot, which Kerb can't tell, so the balance isn't
  /// expected to still cover it.
  final int plannedSavings;

  static const String storeKey = "monzo.lastBalance";

  /// Older than this and it's ignored rather than trusted.
  static const Duration maxAge = Duration(hours: 36);

  static Future<void> save(KerbStore store, int pence, DateTime at) =>
      store.setJson(storeKey, {"p": pence, "t": at.toUtc().toIso8601String()});

  static Future<LastBalance?> load(KerbStore store, DateTime now) async {
    final Map<String, dynamic>? j = await store.getJson(storeKey);
    final DateTime? at =
        j?["t"] is String ? DateTime.tryParse(j!["t"] as String) : null;
    final dynamic p = j?["p"];
    if (at == null || p is! int) return null;
    if (now.toUtc().difference(at.toUtc()) > maxAge) return null;
    return LastBalance(
        pence: p,
        at: at.toUtc(),
        plannedSavings: await readPlannedSavings(store, now));
  }

  /// The balance now: the synced figure less anything logged after it (an
  /// Apple Pay tap since the last sync).
  int availablePence(Iterable<KerbTxn> txns) {
    int now = pence;
    for (final KerbTxn t in txns) {
      if (t.isTransfer) continue;
      if (t.date.toUtc().isAfter(at)) now += t.pence;
    }
    return now;
  }
}
