// Kerb: splits spending into needs and wants. Pure Dart, unit-tested directly.
//
// He should hardly ever have to sort anything. His own answer per merchant
// (Choice) always wins; then come the eating out rule, the category, his listed
// bills, and names Kerb knows. What's left is guessed to be a want when it's
// small. Only a larger payment Kerb can't place stays unsorted and is asked
// about.

import 'dart:math' as math;

import 'package:budget/kerb/bills/bills.dart' show Bill, ListedPayments;
import 'package:budget/kerb/caps/caps_math.dart' show monthContaining;
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/food/food.dart' show FoodRules;
import 'package:budget/kerb/glance/glance_model.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/review/review.dart';

/// Categories that settle it, by id. Shopping isn't here because Monzo's
/// "general" used to land in it.
const Map<String, Choice> categoryDefaults = {
  CashewDefaultCategory.dining: Choice.want,
  CashewDefaultCategory.groceries: Choice.need,
  CashewDefaultCategory.transit: Choice.need,
  CashewDefaultCategory.entertainment: Choice.want,
  CashewDefaultCategory.billsFees: Choice.need,
  CashewDefaultCategory.gifts: Choice.want,
  CashewDefaultCategory.beauty: Choice.want,
  CashewDefaultCategory.travel: Choice.want,
  CashewDefaultCategory.work: Choice.need,
};

/// A payment Kerb can't place is only worth asking about from this size.
const int askFromPence = 2000;

/// Monzo's other categories, by the name they have in Kerb too. General and
/// Cash say nothing about what a payment was for, so they aren't here.
const Map<String, Choice> _nameDefaults = {
  'finances': Choice.need,
  'family': Choice.need,
  'charity': Choice.want,
};

/// Monzo doesn't count these as spending, so neither does Kerb, unless it's
/// rent or he says otherwise.
bool isMoneyMoved(Entry e) =>
    !categoryDefaults.containsKey(e.categoryId) &&
    const {'transfers', 'savings'}.contains(e.category.trim().toLowerCase());

const Set<String> _vagueSources = {'general', 'cash'};

/// Whole words in a payee's name (as [Entry.key]) that settle it when the
/// category doesn't, such as rent paid by bank transfer.
final RegExp _needNames = RegExp(r'\b(rent|landlord|lettings?|mortgage|'
    r'council|tax|hmrc|dvla|insurance|energy|electric|electricity|gas|water|'
    r'broadband|vodafone|giffgaff|o2|ee|bt|pharmacy|chemist|boots|dentist|'
    r'dental|doctors?|opticians?|nursery|school|tesco|sainsburys?|asda|aldi|'
    r'lidl|morrisons|waitrose|co op|tfl|trainline|railway|parking|petrol|'
    r'shell|esso|bp)\b');
final RegExp _wantNames = RegExp(r'\b(amazon|netflix|spotify|disney|steam|'
    r'playstation|xbox|nintendo|ticketmaster|cinema|bet365|paddy power|'
    r'betfred|ladbrokes|william hill|pub|bar)\b');

/// The answer he gave for this merchant, if any.
Choice? savedChoice(Entry e, Map<String, dynamic> choices) {
  if (e.key.isEmpty) return null;
  final Object? saved = choices[e.key];
  return Choice.values.where((c) => c.name == saved).firstOrNull;
}

/// Null means unsorted, or not spending at all ([isMoneyMoved]). [bill]: it
/// looks like a regular commitment.
Choice? kindOf(Entry e, Map<String, dynamic> choices, FoodRules rules,
    {bool bill = false}) {
  final Choice? known = savedChoice(e, choices) ??
      (rules.matches(e) ? Choice.want : categoryDefaults[e.categoryId]);
  if (known != null) return known;
  if (bill || _needNames.hasMatch(e.key)) return Choice.need;
  if (_wantNames.hasMatch(e.key)) return Choice.want;
  final Choice? named = _nameDefaults[
      e.categoryId == CashewDefaultCategory.shopping
          ? e.source
          : e.category.trim().toLowerCase()];
  if (named != null) return named;
  if (e.categoryId == CashewDefaultCategory.shopping &&
      !_vagueSources.contains(e.source)) return Choice.want;
  if (isMoneyMoved(e)) return null;
  return e.pence.abs() < askFromPence ? Choice.want : null;
}

/// Sorts every payment in one ledger the same way, for whichever card asks.
class Sorter {
  Sorter(Iterable<Entry> ledger, this.choices, this.rules,
      {List<Bill> bills = const []}) {
    final ListedPayments listed = ListedPayments(bills);
    final List<Entry> unclear = [];
    for (final Entry e in ledger) {
      if (e.pence < 0 && listed.contains(e.key, e.spent, e.when)) _bills.add(e);
      if (kindOf(e, const {}, rules) == null) unclear.add(e);
    }
    _monthly = {
      for (final Merchant m in rank(unclear))
        if (m.subscription.isNotEmpty) m.key
    };
  }

  final Map<String, dynamic> choices;
  final FoodRules rules;
  final Set<Entry> _bills = {};

  /// Payees Kerb can't place who are paid about the same every month.
  late final Set<String> _monthly;

  Choice? kind(Entry e) => kindOf(e, choices, rules,
      bill: _bills.contains(e) || _monthly.contains(e.key));

  /// Unsorted if any of its payments are.
  Choice? merchantKind(Merchant m) =>
      m.visits.any((e) => kind(e) == null) ? null : kind(m.visits.first);

  /// Kerb worked it out; he hasn't said.
  bool guessed(Entry e) => savedChoice(e, choices) == null;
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
/// covering both periods; anything outside them is ignored. Merchants he
/// [skipped] are never asked about again.
GlanceData computeGlance({
  required List<Entry> entries,
  required Map<String, dynamic> choices,
  required FoodRules rules,
  required DateRange period,
  required DateRange previousPeriod,
  required DateTime now,
  Sorter? sorter,
  Set<String> skipped = const {},
}) {
  final Sorter sorted = sorter ?? Sorter(entries, choices, rules);
  final DateTime today = dateOnly(now.isUtc ? now.toLocal() : now);
  final int daysIn = daysBetween(period.start, today) + 1;
  _Split split(DateRange range) => _Split(
      entries.where((e) => range.contains(e.when) && !e.when.isAfter(now)),
      sorted.kind);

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
        .where((m) =>
            m.key.isNotEmpty &&
            !m.key.startsWith('unnamed') &&
            !skipped.contains(m.key))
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
  _Split(Iterable<Entry> entries, Choice? Function(Entry) kindOf) {
    final Map<String, _Tally> tallies = {};
    for (final Entry e in entries) {
      if (e.pence == 0 || _isIncome(e)) continue;
      final Choice? choice = kindOf(e);
      if (choice == null && isMoneyMoved(e)) continue;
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
