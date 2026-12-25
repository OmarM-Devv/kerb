// Kerb: splits spending into needs and wants. Pure Dart, unit-tested directly.
//
// Uses the answers already saved per merchant in Review (Choice), then the
// food-out rule, then a default for a few of Cashew's built-in categories.
// Anything else is unsorted rather than guessed.

import 'dart:math' as math;

import 'package:budget/kerb/caps/caps_math.dart' show monthContaining;
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/food/food.dart' show FoodRules;
import 'package:budget/kerb/glance/glance_model.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/review/review.dart';

/// Left out on purpose, so unsorted: Shopping (where Monzo's "general" and
/// unrecognised Apple Pay taps land), Work, and Kerb's Transfers category
/// (which can hold rent).
const Map<String, Choice> categoryDefaults = {
  CashewDefaultCategory.dining: Choice.want,
  CashewDefaultCategory.groceries: Choice.need,
  CashewDefaultCategory.transit: Choice.need,
  CashewDefaultCategory.entertainment: Choice.want,
  CashewDefaultCategory.billsFees: Choice.need,
  CashewDefaultCategory.gifts: Choice.want,
  CashewDefaultCategory.beauty: Choice.want,
  CashewDefaultCategory.travel: Choice.want,
};

/// Null means unsorted.
Choice? kindOf(Entry e, Map<String, dynamic> choices, FoodRules rules) {
  if (e.key.isNotEmpty) {
    for (final Choice c in Choice.values) {
      if (choices[e.key] == c.name) return c;
    }
  }
  if (rules.matches(e)) return Choice.want;
  return categoryDefaults[e.categoryId];
}

/// The same pay period safe to spend uses (it starts when pay lands early),
/// and the one before it. Calendar months until payday is set. [txns] should
/// cover [glanceFetchRange].
({DateRange period, DateRange previous}) glancePeriods(
    PaydaySettings? payday, Iterable<KerbTxn> txns, DateTime now) {
  DateRange periodAt(DateTime day) => payday != null && payday.isValid
      ? budgetPayPeriod(payday, txns, day)
      : monthContaining(day);
  final DateRange period = periodAt(now);
  final DateRange before = periodAt(addDays(period.start, -1));
  // Early pay cuts the last period short of its scheduled end.
  return (period: period, previous: DateRange(before.start, period.start));
}

/// Transactions [glancePeriods] needs to spot early pay in either period.
DateRange glanceFetchRange(PaydaySettings payday, DateTime now) {
  final DateRange current = budgetFetchRange(payday, now);
  final DateTime lastPeriod =
      addDays(currentPayPeriod(payday, now).start, -1);
  return current.union(budgetFetchRange(payday, lastPeriod));
}

/// [entries] is the ledger from readEntries (transfers already left out),
/// covering both periods; anything outside them is ignored.
GlanceData computeGlance({
  required List<Entry> entries,
  required Map<String, dynamic> choices,
  required FoodRules rules,
  required DateRange period,
  required DateRange previousPeriod,
  required DateTime now,
}) {
  final DateTime today = dateOnly(now.isUtc ? now.toLocal() : now);
  final int daysIn = daysBetween(period.start, today) + 1;
  _Split split(DateRange range) => _Split(
      entries.where((e) => range.contains(e.when) && !e.when.isAfter(now)),
      choices,
      rules);

  final _Split sofar = split(_firstDays(period, daysIn));
  final DateRange samePoint = _firstDays(previousPeriod, daysIn);
  final bool hadLedger = entries.any((e) => samePoint.contains(e.when));
  return GlanceData(
    period: period,
    hasData: sofar.hasPurchases,
    wantTodayPence: period.contains(today)
        ? split(DateRange(today, addDays(today, 1))).total(Choice.want)
        : 0,
    needPence: sofar.total(Choice.need),
    wantPence: sofar.total(Choice.want),
    unsortedPence: sofar.total(null),
    wantAtSamePointLastPeriodPence:
        hadLedger ? split(samePoint).total(Choice.want) : null,
    topWants: sofar.merchants(Choice.want),
    // Without a real name there is nothing to save an answer against.
    askAbout: sofar
        .merchants(null)
        .where((m) => m.key.isNotEmpty && m.key != 'unnamed')
        .firstOrNull,
  );
}

/// The first [days] calendar days of [range], or all of it if shorter.
DateRange _firstDays(DateRange range, int days) => DateRange(
    range.start,
    addDays(range.start,
        math.max(0, math.min(days, range.lengthInDays))));

bool _isIncome(Entry e) =>
    e.categoryId == CashewDefaultCategory.income ||
    (e.pence > 0 && e.source == 'income');

/// Spending per merchant and kind, less refunds.
class _Split {
  _Split(Iterable<Entry> entries, Map<String, dynamic> choices,
      FoodRules rules) {
    final Map<String, _Tally> tallies = {};
    for (final Entry e in entries) {
      if (e.pence == 0 || _isIncome(e)) continue;
      final Choice? choice = kindOf(e, choices, rules);
      final Choice? kind = choice == Choice.waste ? Choice.want : choice;
      final _Tally t = tallies[e.key.isEmpty ? '#${e.name}' : e.key] ??=
          _Tally();
      if (e.pence < 0) {
        (t.purchases[kind] ??= []).add(e);
      } else {
        t.refunds.update(kind, (v) => v + e.pence, ifAbsent: () => e.pence);
      }
    }
    for (final _Tally t in tallies.values) {
      if (t.purchases.isNotEmpty) hasPurchases = true;
      t.net().forEach((kind, pence) {
        if (pence == 0) return;
        final List<Entry> visits = t.purchases[kind]!;
        (_byKind[kind] ??= []).add(
            GlanceMerchant(visits.first.key, visits.first.name, pence)
              ..visits.addAll(visits));
      });
    }
    for (final List<Merchant> list in _byKind.values) {
      list.sort((a, b) {
        final int bySize = b.total.compareTo(a.total);
        return bySize != 0 ? bySize : a.name.compareTo(b.name);
      });
    }
  }

  bool hasPurchases = false;
  final Map<Choice?, List<Merchant>> _byKind = {};

  List<Merchant> merchants(Choice? kind) => _byKind[kind] ?? const [];
  int total(Choice? kind) => merchants(kind).fold(0, (n, m) => n + m.total);
}

class _Tally {
  final Map<Choice?, List<Entry>> purchases = {};
  final Map<Choice?, int> refunds = {};

  /// A refund comes off purchases of its own kind first. It can be filed
  /// under another category, so what's left comes off the merchant's other
  /// purchases, largest first. Never below zero.
  Map<Choice?, int> net() {
    final Map<Choice?, int> left = {
      for (final p in purchases.entries) p.key: spend(p.value)
    };
    int take(Choice? kind, int pence) {
      final int used = math.min(left[kind] ?? 0, pence);
      if (used > 0) left[kind] = left[kind]! - used;
      return pence - used;
    }

    int spare = 0;
    refunds.forEach((kind, pence) => spare += take(kind, pence));
    final List<Choice?> largestFirst = left.keys.toList()
      ..sort((a, b) => left[b]!.compareTo(left[a]!));
    for (final Choice? kind in largestFirst) {
      spare = take(kind, spare);
    }
    return left;
  }
}
