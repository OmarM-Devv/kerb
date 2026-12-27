// Kerb: the Monzo balance (excluding pots) from the last sync, so safe to
// spend can never be more than the money actually in the account.
// Local only (KerbStore); never logged.

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/savings/reserve.dart';

class LastBalance {
  const LastBalance(
      {required this.pence,
      required this.at,
      this.savedAlready = 0,
      this.carried = 0,
      this.billsToday = 0});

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

  /// Bills that were held back until they left the account today, in pence, so
  /// they aren't counted against today's allowance.
  final int billsToday;

  static const String storeKey = "monzo.lastBalance";

  /// Older than this and it's ignored once new pay may have come in since.
  static const Duration maxAge = Duration(hours: 36);

  /// Pay has landed by this many days into a pay period. An older balance read
  /// after that still limits the rest of the period: without it, safe to spend
  /// would jump up just because Kerb couldn't reach Monzo.
  static const int payLandsDays = 2;

  static Future<void> save(KerbStore store, int pence, DateTime at) =>
      store.setJson(storeKey, {"p": pence, "t": at.toUtc().toIso8601String()});

  static Future<LastBalance?> load(KerbStore store, DateTime now) async {
    final Map<String, dynamic>? j = await store.getJson(storeKey);
    final DateTime? at =
        j?["t"] is String ? DateTime.tryParse(j!["t"] as String) : null;
    final dynamic p = j?["p"];
    if (at == null || p is! int) return null;
    final notes = await readBalanceNotes(store, now, at);
    final DateTime? start = notes.start;
    if (now.toUtc().difference(at.toUtc()) > maxAge &&
        (start == null || at.isBefore(addDays(start, payLandsDays)))) {
      return null;
    }
    return LastBalance(
        pence: p,
        at: at.toUtc(),
        savedAlready: notes.saved,
        carried: notes.carried,
        billsToday: notes.billsToday);
  }

  /// The balance now: the synced figure less anything logged after it (an
  /// Apple Pay tap since the last sync).
  int availablePence(Iterable<KerbTxn> txns) {
    int now = pence;
    for (final KerbTxn t in txns) {
      if (t.isTransfer || t.isCash) continue;
      if (t.date.toUtc().isAfter(at)) now += t.pence;
    }
    return now;
  }
}
