import 'dart:math' as math;

import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/categorise/categoriser.dart'
    show CashewDefaultCategory;
import 'package:budget/kerb/categorise/monzo_categories.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/review/review.dart';

const weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday'
];
/// Matched as whole words anywhere in a normalised name.
const brands = [
  'deliveroo',
  'uber eats',
  'ubereats',
  'uber payments eats',
  'just eat',
  'justeat',
  'greggs',
  'mcdonald s',
  'mcdonalds',
  'pret',
  'kfc',
  'subway',
  'burger king',
  'domino s',
  'dominos',
  'pizza hut',
  'pizza express',
  'pizzaexpress',
  'nando s',
  'nandos',
  'leon restaurants',
  'itsu',
  'wasabi',
  'wagamama',
  'five guys',
  'taco bell',
  'popeyes',
  'wingstop',
  'costa coffee',
  'starbucks',
  'caffe nero',
  'caff nero', // normaliseMerchant drops the è
  'tim hortons',
  'pepes piri piri',
  'pepe s piri piri',
  'papa johns',
  'papa john s',
  'chicken cottage',
  'morley s',
  'morleys',
  'tortilla',
  'german doner kebab',
  'wendy s',
  'wendys',
  'shake shack',
  'jollibee',
  'krispy kreme'
];

/// Also people's names or other firms, so only as the whole name.
const wholeBrands = {'costa', 'leon'};

bool brandMatch(String key) =>
    wholeBrands.contains(key) ||
    brands.any((brand) => ' $key '.contains(' $brand '));

/// Stands in for a category, as eating out isn't only one.
const foodOutPk = 'kerb.foodOut';

/// What counts as eating out. Monzo's category decides, so the total matches
/// Monzo's, unless he tagged the merchant or moved the payment himself. The
/// built-in names only decide for a payment Monzo hasn't reported yet.
class FoodRules {
  FoodRules(this.tags,
      {this.eatingOut = const {}, this.notEatingOut = const {}});
  final Set<String> tags;

  /// Merchants Monzo mostly files as eating out, and built-in names it mostly
  /// doesn't. For payments it hasn't reported yet.
  final Set<String> eatingOut, notEatingOut;

  bool matches(Entry e) {
    if (tags.contains(e.key) || e.categoryId == CashewDefaultCategory.dining)
      return true;
    // Shopping and General are also where Kerb puts a tap it knows nothing
    // about, so they don't show that he moved it.
    if (e.categoryId.isNotEmpty &&
        e.categoryId != CashewDefaultCategory.shopping &&
        !(e.source == null && e.categoryId == MonzoCategoryPk.general)) {
      return false;
    }
    if (e.source != null) return e.source == 'eating_out';
    return eatingOut.contains(e.key) ||
        brandMatch(e.key) && !notEatingOut.contains(e.key);
  }

  /// Adds what [entries] show about each merchant.
  FoodRules learnFrom(Iterable<Entry> entries) {
    final votes = <String, int>{};
    for (final e in entries) {
      if (e.source == null || e.spent == 0 || !_named(e)) continue;
      final vote = FoodRules(const {}).matches(e) ? 1 : -1;
      votes.update(e.key, (n) => n + vote, ifAbsent: () => vote);
    }
    return FoodRules(tags, eatingOut: {
      for (final v in votes.entries)
        if (v.value > 0) v.key
    }, notEatingOut: {
      for (final v in votes.entries)
        if (v.value < 0 && !tags.contains(v.key) && brandMatch(v.key)) v.key
    });
  }
}

bool _named(Entry e) => e.key.isNotEmpty && !e.key.startsWith('unnamed');

/// What each purchase cost once refunds are taken off. A refund goes against
/// an order of the same amount from that merchant if there is one, else the
/// latest ones, and never below zero.
Map<Entry, int> lessRefunds(Iterable<Entry> entries) {
  final cost = <Entry, int>{};
  final open = <String, List<Entry>>{};
  final oldestFirst = entries.toList()
    ..sort((a, b) {
      final byTime = a.when.compareTo(b.when);
      return byTime != 0 ? byTime : a.pence.compareTo(b.pence);
    });
  for (final e in oldestFirst) {
    if (e.spent > 0) {
      cost[e] = e.spent;
      if (_named(e)) (open[e.key] ??= []).add(e);
      continue;
    }
    final orders = open[e.key] ?? [];
    var back = e.pence;
    while (back > 0 && orders.isNotEmpty) {
      final same = orders.lastIndexWhere((o) => cost[o] == back);
      final i = same < 0 ? orders.length - 1 : same;
      final used = math.min(back, cost[orders[i]]!);
      cost.update(orders[i], (n) => n - used);
      back -= used;
      if (cost[orders[i]] == 0) orders.removeAt(i);
    }
  }
  return cost;
}

DateRange prepWeek(DateTime day, int weekday) {
  final start = addDays(day, -((day.weekday - weekday) % 7));
  return DateRange(start, addDays(start, 7));
}

class Prep {
  const Prep(this.pence, this.meals);
  final int pence, meals;
  int get perMeal => meals == 0 ? 0 : (pence / meals).round();
  Map<String, int> toJson() => {'cost': pence, 'meals': meals};
  factory Prep.fromJson(Map<String, dynamic>? data) =>
      Prep(data?['cost'] ?? 0, data?['meals'] ?? 0);
}

/// Use complete pre-setup calendar buckets with ledger activity. Never let
/// new habits shift the benchmark. A week at the limit meets the target.
class FoodWeek {
  FoodWeek(List<Entry> entries, FoodRules tagged, DateTime now,
      DateTime started, this.day, this.limit)
      : week = prepWeek(now, day),
        rules = tagged.learnFrom(entries) {
    final cost = lessRefunds(entries.where((e) => !e.when.isAfter(now)));
    final cutoff = DateTime(started.year, started.month);
    final from = DateTime(started.year, started.month - 12);
    final history = <DateTime, int>{};
    final totals = <DateTime, int>{};
    for (final e in entries) {
      if (e.when.isAfter(now)) continue;
      final date = e.when;
      final month = DateTime(date.year, date.month);
      final past = !date.isBefore(from) && date.isBefore(cutoff);
      if (past) history[month] ??= 0;
      final spent = cost[e] ?? 0;
      if (spent == 0 || !rules.matches(e)) continue;
      if (past) history[month] = history[month]! + spent;
      if (month.year == now.year && month.month == now.month)
        monthSpent += spent;
      final start = prepWeek(date, day).start;
      totals[start] = (totals[start] ?? 0) + spent;
      if (start == week.start) visits++;
    }
    baseline = history.isEmpty
        ? 25000
        : (history.values.reduce((a, b) => a + b) / history.length).round();
    hasHistory = history.isNotEmpty;
    spent = totals[week.start] ?? 0;
    last = totals[addDays(week.start, -7)] ?? 0;
    for (var w = addDays(week.start, -7);
        !w.isBefore(dateOnly(started));
        w = addDays(w, -7)) {
      if ((totals[w] ?? 0) > limit) break;
      streak++;
    }
  }
  final DateRange week;
  final FoodRules rules;
  final int limit, day;
  late final bool hasHistory;
  late final int spent, last, baseline;
  int visits = 0, monthSpent = 0, streak = 0;
  int get kept => baseline - monthSpent;
  CapStatus get status => CapStatus(
      cap: CategoryCap(
          categoryPk: foodOutPk,
          limit: limit / 100,
          period: CapPeriod.weekly),
      range: week,
      spent: spent / 100);

  // Only normalised food names and weekly aggregates, never credentials,
  // balances, card details or transaction history.
  Map<String, Object> snapshot() => {
        'start': week.key,
        'day': day,
        'cap': limit,
        'spent': spent,
        'brands': brands,
        'names': [
          for (final s in {
            ...wholeBrands,
            ...rules.tags,
            ...rules.eatingOut.take(100)
          })
            if (s.length <= 96) s
        ],
        'not': rules.notEatingOut.toList()
      };
}

DateTime nextPrepReminder(DateTime now, int day) {
  final start = prepWeek(now, day).start;
  final morning = DateTime(start.year, start.month, start.day, 9);
  return morning.isAfter(now)
      ? morning
      : DateTime(start.year, start.month, start.day + 7, 9);
}
