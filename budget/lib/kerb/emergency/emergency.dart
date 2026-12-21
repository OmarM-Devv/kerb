// Kerb: emergency fund goal. Pure Dart, in pence, unit-tested directly.
// The target and other savings are typed by him; pot balances are read-only.

import 'dart:math' as math;

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/savings/savings_math.dart';

/// What he set up.
class FundSettings {
  const FundSettings({required this.target, this.other = 0, this.potIds});

  final int target;

  /// Cash savings outside Monzo.
  final int other;

  /// The Monzo pots that count; null means every active pot.
  final Set<String>? potIds;

  static const String key = "emergency.fund";

  Map<String, dynamic> toJson() => {
        "target": target,
        "other": other,
        if (potIds != null) "pots": potIds!.toList(),
      };

  static FundSettings? fromJson(Map<String, dynamic>? j) {
    final dynamic target = j?["target"], other = j?["other"], ids = j?["pots"];
    if (target is! int || target <= 0) return null;
    return FundSettings(
        target: target,
        other: other is int ? other : 0,
        potIds: ids is List ? ids.whereType<String>().toSet() : null);
  }

  static Future<FundSettings?> load(KerbStore store) async =>
      fromJson(await store.getJson(key));

  /// Null removes the goal.
  static Future<void> save(KerbStore store, FundSettings? fund) async {
    await store.setJson(key, fund?.toJson());
    kerbBudgetSettingsChanged.value++;
  }
}

/// Average kept per month (money in less money out) over up to 3 complete
/// calendar months. [rows] already leave out pot transfers and moves between
/// his own accounts.
class Pace {
  const Pace(this.perMonth, this.months);

  factory Pace.from(Iterable<Entry> rows, DateTime now) {
    DateTime? first;
    for (final Entry e in rows) {
      if (first == null || e.when.isBefore(first)) first = e.when;
    }
    int kept = 0, months = 0;
    for (int i = 1; i <= maxMonths && first != null; i++) {
      final DateTime start = DateTime(now.year, now.month - i);
      // A month his history only partly covers isn't complete. Allow the
      // first day: few people spend at midnight on the 1st.
      if (dateOnly(first).isAfter(start)) break;
      final DateRange month =
          DateRange(start, DateTime(now.year, now.month - i + 1));
      kept += rows
          .where((e) => month.contains(e.when))
          .fold(0, (n, e) => n + e.pence);
      months++;
    }
    return Pace(months == 0 ? 0 : (kept / months).floor(), months);
  }

  static const int maxMonths = 3;
  final int perMonth;

  /// Complete months averaged; 0 when there isn't one yet.
  final int months;
}

class FundProgress {
  FundProgress(this.settings, List<MonzoPot>? pots, this.pace, this.now)
      : potsKnown = pots != null,
        inPots = [
          for (final MonzoPot p in pots ?? const <MonzoPot>[])
            if (!p.deleted && (settings.potIds?.contains(p.id) ?? true))
              p.balancePence
        ].fold(0, (a, b) => a + b);

  final FundSettings settings;
  final Pace pace;
  final DateTime now;

  /// False while pots are loading or Monzo isn't connected.
  final bool potsKnown;
  final int inPots;

  GoalProgress get _goal => GoalProgress(
      target: settings.target, other: settings.other, pots: inPots);
  int get saved => _goal.saved;
  int get left => _goal.left;
  double get fraction => _goal.fraction;
  bool get full => left == 0;

  /// Pot money this fund uses up. Only the rest counts towards the general
  /// savings goal, so the same pound never fills both bars.
  int get potsUsed =>
      math.min(inPots, math.max(0, settings.target - settings.other));

  /// First day of the month it fills at this pace. Null when full, when
  /// there's no history, when nothing is being kept, or when it would take
  /// more than 50 years.
  DateTime? get estimate {
    if (full || pace.months == 0 || pace.perMonth <= 0) return null;
    final int months = (left + pace.perMonth - 1) ~/ pace.perMonth;
    return months > 600 ? null : DateTime(now.year, now.month + months);
  }

  /// One line on when it fills.
  String outlook(String Function(int) money) {
    if (full) return "Emergency fund full";
    if (pace.months == 0) {
      return "Kerb needs one full month of history to estimate a date";
    }
    final DateTime? date = estimate;
    if (date == null) return "Not on track at your current pace";
    return "Around ${_months[date.month - 1]} ${date.year} "
        "at ${money(pace.perMonth)} a month";
  }
}

const List<String> _months = [
  "January", "February", "March", "April", "May", "June", "July", //
  "August", "September", "October", "November", "December"
];
