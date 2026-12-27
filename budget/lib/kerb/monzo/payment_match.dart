// Kerb: pairs Monzo payments with rows already in the app that no payment is
// tied to yet: earlier imports whose link was lost, Apple Pay taps, and
// payments he typed in himself.
//
// Every possible pair is ranked and the best, closest pairs are taken first,
// so one payment can't take the row that belongs to another.
//
// Pure Dart, unit-tested through monzo_sync.dart.

import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/monzo/monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/shortcuts/apple_pay_card.dart';
import 'package:budget/kerb/shortcuts/tap_log.dart';

class PaymentMatch {
  const PaymentMatch(this.payment, this.row, this.fit, this.gap);

  final MonzoTransaction payment;
  final LedgerTransaction row;
  final Fit fit;
  final Duration gap;
}

/// Declined, or nothing taken: the row must not count.
bool isVoid(MonzoTransaction t) => t.isDeclined || t.amountPence == 0;

/// Same minute. Cashew resets the seconds on balance corrections.
bool sameMinute(DateTime a, DateTime b) =>
    a.millisecondsSinceEpoch ~/ 60000 == b.millisecondsSinceEpoch ~/ 60000;

class PaymentMatcher {
  const PaymentMatcher({
    required this.taps,
    required this.cards,
    required this.loose,
    this.since,
    this.until,
  });

  final Map<String, LoggedTap> taps;
  final MonzoCards cards;

  /// Links may have been lost (a restore), so a row whose date or name he
  /// changed is worth asking about.
  final bool Function(MonzoTransaction t) loose;

  /// The range being read: rows outside it belong to payments not seen here.
  final DateTime? since, until;

  /// Monzo transaction id -> the row it already is.
  Map<String, PaymentMatch> pair(
      Iterable<MonzoTransaction> payments, List<LedgerTransaction> rows) {
    final List<PaymentMatch> all = [
      for (final MonzoTransaction t in payments)
        for (final LedgerTransaction r in rows)
          if (_fit(t, r) case final Fit fit)
            PaymentMatch(t, r, fit, timeOf(r).difference(t.created).abs())
    ]..sort((a, b) {
        final int byRank = a.fit.rank.compareTo(b.fit.rank);
        return byRank != 0 ? byRank : a.gap.compareTo(b.gap);
      });
    final Map<String, PaymentMatch> pairs = {};
    final Set<String> taken = {};
    for (final PaymentMatch m in all) {
      if (pairs.containsKey(m.payment.id) || !taken.add(m.row.pk)) continue;
      pairs[m.payment.id] = m;
    }
    return pairs;
  }

  DateTime timeOf(LedgerTransaction r) => taps[r.pk]?.time ?? r.date;

  Fit? _fit(MonzoTransaction t, LedgerTransaction r) => switch (r.kind) {
        RowKind.monzo => _import(t, r),
        RowKind.applePay => _tap(t, r),
        RowKind.manual => _manual(t, r),
      };

  Fit? _import(MonzoTransaction t, LedgerTransaction r) {
    final bool amount = r.pence == t.amountPence;
    final bool name = r.name.trim() == t.title.trim();
    if (sameMinute(t.created, r.date)) {
      if (isVoid(t)) {
        return name || amount && r.pence != 0
            ? (rank: 20, unsure: false)
            : null;
      }
      if (amount) return (rank: name ? 0 : 1, unsure: false);
      if (name) return (rank: 3, unsure: false);
    }
    // Its date was changed in the app.
    if (!isVoid(t) &&
        loose(t) &&
        amount &&
        _near(t, r) &&
        _inRange(r) &&
        merchantsSimilar(r.name, t.title)) return (rank: 10, unsure: true);
    return null;
  }

  Fit? _tap(MonzoTransaction t, LedgerTransaction r) {
    // A tap is always money out, so it's never pay or a refund.
    if (t.amountPence > 0) return null;
    final LoggedTap? logged = taps[r.pk];
    final Fit? fit = fitTap(
      sameAmount: (logged?.pence ?? r.pence) == t.amountPence,
      tapMerchant: logged?.merchant ?? r.name,
      paymentMerchant: t.title,
      gap: timeOf(r).difference(t.created).abs(),
      otherCard: cards.isOther(r.card),
    );
    if (!isVoid(t)) return fit;
    // Declined: only a tap that can't be anything else, and only once every
    // payment that went through has had its pick.
    return fit != null && !fit.unsure && fit.rank <= 4
        ? (rank: 21, unsure: false)
        : null;
  }

  Fit? _manual(MonzoTransaction t, LedgerTransaction r) {
    if (isVoid(t) || r.pence != t.amountPence || !_near(t, r)) return null;
    if (_named(r.name) && _named(t.title) && merchantsSimilar(r.name, t.title)) {
      return (rank: 11, unsure: true);
    }
    final DateTime a = t.created.toLocal(), b = r.date.toLocal();
    return loose(t) &&
            a.year == b.year &&
            a.month == b.month &&
            a.day == b.day
        ? (rank: 12, unsure: true)
        : null;
  }

  static bool _named(String s) => normaliseMerchant(s).isNotEmpty;

  static bool _near(MonzoTransaction t, LedgerTransaction r) =>
      r.date.toUtc().difference(t.created).abs() <= defaultDedupeWindow;

  bool _inRange(LedgerTransaction r) =>
      (since == null || !r.date.isBefore(since!)) &&
      (until == null || !r.date.isAfter(until!));
}
