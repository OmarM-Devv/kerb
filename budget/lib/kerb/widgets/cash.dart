// Kerb: cash he spends, without counting it twice.
//
// Monzo reports money from a cash machine as spending, so Kerb imports it that
// way. If he takes out £20 and then logs £7.50 of it as eating out, the month
// would be £27.50 instead of £20. So cash he logs comes off the withdrawal it
// came from: £12.50 left there, £7.50 in eating out. Cash with no withdrawal
// behind it (birthday money, say) counts in full. Delete or change the cash
// payment and the withdrawal goes back up.
//
// Cash payments are the ones in his Cash account.
//
// Pure Dart; cash_app.dart connects it to the database.

import 'dart:math' as math;

/// Cash is only taken to be from a withdrawal this recent.
const Duration cashLasts = Duration(days: 31);

/// Money taken out of a cash machine. Pence, positive.
class Withdrawal {
  const Withdrawal(
      {required this.pk,
      required this.when,
      required this.pence,
      required this.counted,
      required this.ours});

  final String pk;
  final DateTime when;

  /// What Monzo says was taken out.
  final int pence;

  /// What counts as spending in Kerb now.
  final int counted;

  /// False when he changed it, deleted it or filed it as a transfer. It's then
  /// left alone, and the part he took out of it is what his cash used.
  final bool ours;
}

class CashSpend {
  const CashSpend(this.when, this.pence);
  final DateTime when;
  final int pence;
}

class CashPlan {
  /// Pairs each payment with the withdrawals before it, the latest first.
  CashPlan(List<Withdrawal> withdrawals, List<CashSpend> spends)
      : _all = List.of(withdrawals)..sort((a, b) => b.when.compareTo(a.when)) {
    for (final Withdrawal w in _all) {
      _left[w] = w.ours ? w.pence : math.max(0, w.pence - w.counted);
    }
    for (final CashSpend s in List.of(spends)
      ..sort((a, b) => a.when.compareTo(b.when))) {
      int owed = s.pence;
      for (final Withdrawal w in _from(s.when)) {
        final int part = math.min(owed, _left[w]!);
        _left[w] = _left[w]! - part;
        owed -= part;
      }
    }
  }

  final List<Withdrawal> _all;
  final Map<Withdrawal, int> _left = {};

  Iterable<Withdrawal> _from(DateTime t) => _all.where((w) =>
      !w.when.isAfter(t) && t.difference(w.when) <= cashLasts);

  /// What each withdrawal should count as, by pk. Only the ones to change.
  late final Map<String, int> changes = {
    for (final Withdrawal w in _all)
      if (w.ours && _left[w] != w.counted) w.pk: _left[w]!
  };

  /// Cash he may still have on him, already counted as spent.
  int inHand(DateTime now) => _from(now)
      .where((w) => w.ours)
      .fold(0, (n, w) => n + _left[w]!);
}
