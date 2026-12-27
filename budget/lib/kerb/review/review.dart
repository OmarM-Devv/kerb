import 'dart:math' as math;
import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/payday/dates.dart';

enum Choice { need, want, waste }

class Entry {
  Entry(this.when, this.name, this.category, this.pence,
      {this.source, this.categoryId = '', this.pk});
  final DateTime when;
  final String name, category, categoryId;
  final String? source;

  /// The app's own id for this payment, to change or open it.
  final String? pk;
  final int pence;
  late final key = normaliseMerchant(name);
  int get spent => math.max(0, -pence);
  bool get dining =>
      source == 'eating_out' || (source == null && categoryId == '1');
  bool get bill => source == 'bills' || categoryId == '6';
}

int spend(Iterable<Entry> entries) =>
    entries.fold(0, (sum, e) => sum + e.spent);

class Merchant {
  Merchant(this.key, this.name);
  final String key, name;
  final List<Entry> visits = [];
  late final total = spend(visits);
  int get average => (total / visits.length).round();

  /// Find a run of at least three charges. Ignore unrelated purchases
  /// and allow short months, weekends and small price changes.
  late final subscription = _findSubscription();
  List<Entry> _findSubscription() {
    if (key.isEmpty || visits.length < 3) return [];
    final sorted = visits.toList()..sort((a, b) => b.when.compareTo(a.when));
    for (final anchor in sorted) {
      final run = [anchor];
      for (final other in sorted) {
        final gap = daysBetween(other.when, run.last.when);
        if (gap > 35) break;
        if (gap >= 25 &&
            (anchor.spent - other.spent).abs() * 10 <= anchor.spent) {
          run.add(other);
        }
      }
      if (run.length >= 3) return run;
    }
    return [];
  }
}

List<Merchant> rank(Iterable<Entry> entries) {
  final byName = <String, Merchant>{};
  for (final e in entries.where((e) => e.spent > 0)) {
    final id = e.key.isEmpty ? '#${e.name}' : e.key;
    (byName[id] ??= Merchant(e.key, e.name)).visits.add(e);
  }
  return byName.values.toList()..sort((a, b) => b.total.compareTo(a.total));
}

class Month {
  Month(this.start);
  final DateTime start;
  int income = 0, out = 0, waste = 0;
  int get kept => income - out;
  final byCategory = <String, int>{};
}

class YearReview {
  YearReview(List<Entry> data, DateTime now,
      {Map<String, dynamic> choices = const {}, bool Function(Entry)? isFood})
      : months = List.generate(
            12, (i) => Month(DateTime(now.year, now.month - 11 + i))) {
    for (final e in data) {
      if (e.when.isBefore(months.first.start) || e.when.isAfter(now)) continue;
      entries.add(e);
      final month =
          months[11 + (e.when.year - now.year) * 12 + e.when.month - now.month];
      if (e.pence >= 0) {
        month.income += e.pence;
        continue;
      }
      month.out += e.spent;
      month.byCategory
          .update(e.category, (v) => v + e.spent, ifAbsent: () => e.spent);
      categories.update(e.category, (v) => v + e.spent,
          ifAbsent: () => e.spent);
      if (e.key.isNotEmpty && choices[e.key] == Choice.waste.name)
        month.waste += e.spent;
      if (isFood?.call(e) ?? e.dining) {
        food.add(e);
        weekdays[e.when.weekday - 1] += e.spent;
        hours[e.when.hour] += e.spent;
      }
    }
  }
  final List<Month> months;
  final entries = <Entry>[], food = <Entry>[];
  final weekdays = List.filled(7, 0), hours = List.filled(24, 0);
  final categories = <String, int>{};
  late final merchants = rank(entries);
  late final foodMerchants = rank(food)
    ..sort((a, b) => b.visits.length.compareTo(a.visits.length));
  late final totalIn = months.fold<int>(0, (n, m) => n + m.income);
  late final totalOut = spend(entries);
  late final foodTotal = spend(food);
  late final waste = months.fold<int>(0, (n, m) => n + m.waste);
  late final periods =
      entries.map((e) => (e.when.year, e.when.month)).toSet().length;
  int get annualFood => periods == 0 ? 0 : (foodTotal * 12 / periods).round();
}
