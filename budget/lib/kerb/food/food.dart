import 'package:budget/kerb/caps/caps_math.dart';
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
  'nando s',
  'nandos',
  'leon',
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
  'tim hortons',
  'pepes piri piri',
  'papa johns',
  'papa john s',
  'chicken cottage',
  'morley s',
  'tortilla',
  'german doner kebab',
  'wendy s',
  'shake shack',
  'jollibee',
  'krispy kreme'
];

bool brandMatch(String key) =>
    brands.any((brand) => ' $key '.contains(' $brand '));

class FoodRules {
  FoodRules(this.tags);
  final Set<String> tags;
  bool matches(Entry e) =>
      e.dining || brandMatch(e.key) || tags.contains(e.key);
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
  FoodWeek(List<Entry> entries, this.rules, DateTime now, DateTime started,
      this.day, this.limit)
      : week = prepWeek(now, day) {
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
      if (e.spent == 0 || !rules.matches(e)) continue;
      if (past) history[month] = history[month]! + e.spent;
      if (month.year == now.year && month.month == now.month)
        monthSpent += e.spent;
      final start = prepWeek(date, day).start;
      totals[start] = (totals[start] ?? 0) + e.spent;
      if (start == week.start) visits++;
      if (e.source == 'eating_out' && e.key.isNotEmpty && !brandMatch(e.key))
        learned.add(e.key);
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
  final learned = <String>{};
  late final bool hasHistory;
  late final int spent, last, baseline;
  int visits = 0, monthSpent = 0, streak = 0;
  int get kept => baseline - monthSpent;
  CapStatus get status => CapStatus(
      cap: CategoryCap(
          categoryPk: 'kerb.foodOut',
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
        'names': {...rules.tags, ...learned.take(100)}
            .where((s) => s.length <= 96)
            .toList()
      };
}

DateTime nextPrepReminder(DateTime now, int day) {
  final start = prepWeek(now, day).start;
  final morning = DateTime(start.year, start.month, start.day, 9);
  return morning.isAfter(now)
      ? morning
      : DateTime(start.year, start.month, start.day + 7, 9);
}
