// Kerb: the Monzo balance (excluding pots) from the last sync, so safe to
// spend can never be more than the money actually in the account.
// Local only (KerbStore); never logged.

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/savings/reserve.dart';

class LastBalance {
  const LastBalance(
      {required this.pence,
      required this.at,
      this.savedAlready = 0,
      this.carried = 0});

  /// Current account balance, without pots, in pence.
  final int pence;

  /// When Monzo reported it.
  final DateTime at;

  /// How much of this period's planned savings has left the account, in pence,
  /// so the balance needn't cover it again.
  final int savedAlready;

  /// Bills due just before payday that leave on or after it, in pence. Last
  /// period's pay was held back for them, so they don't come out of this one;
  /// the balance still has to cover them.
  final int carried;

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
    final notes = await readBalanceNotes(store, now, at);
    return LastBalance(
        pence: p,
        at: at.toUtc(),
        savedAlready: notes.saved,
        carried: notes.carried);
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
