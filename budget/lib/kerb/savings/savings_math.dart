// Kerb: all calculations use pence and half-open, local calendar cycles.
import 'dart:math' as math;
import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/review/review.dart';

int _pence(double amount) => (amount * 100).round();

// Allow for partial weeks. Round the reserve up, never the transfer.
int weeklyAllowance(int weekly, DateRange cycle) =>
    (weekly * cycle.lengthInDays + 6) ~/ 7;

int capAllowance(List<CategoryCap> caps, DateRange cycle) =>
    caps.fold(0, (sum, cap) {
      final amount = _pence(cap.limit);
      return sum +
          (cap.period == CapPeriod.weekly
              ? weeklyAllowance(amount, cycle)
              : amount);
    });

class GoalProgress {
  const GoalProgress(
      {required this.target, required this.other, this.pots, this.by});
  final int? target, pots;
  final int other;
  final DateTime? by;
  int get saved => (pots ?? 0) + other;
  int get left => math.max(0, (target ?? 0) - saved);
  double get fraction =>
      (target ?? 0) <= 0 ? 0 : (saved / target!).clamp(0.0, 1.0);
}

class PayPlan {
  const PayPlan(
      {required this.period,
      required this.income,
      required this.bills,
      required this.subscriptions,
      required this.reserve,
      required this.caps,
      required this.weekly,
      this.everyday = 0,
      this.everydayCycles = 0});
  final DateRange period;
  final int income, bills, subscriptions, reserve, caps, weekly;

  /// Typical spending this cycle on everything that is not a bill, a
  /// subscription or food out (groceries, transport, shopping, rent paid by
  /// transfer...), from the average of recent complete pay cycles.
  final int everyday;

  /// How many complete past cycles [everyday] is based on. With none, Kerb
  /// cannot know what he needs to live on, so it never suggests saving.
  final int everydayCycles;
  int get food => weeklyAllowance(weekly, period);

  /// Caps limit some everyday categories, so they are part of everyday
  /// spending, not on top of it: reserve whichever is larger.
  int get living => math.max(caps, everyday);
  bool get hasHistory => everydayCycles > 0;
  int get balance => income - bills - subscriptions - reserve - living - food;
  int get savings => hasHistory ? math.max(0, balance) : 0;

  // Preserve exactly the calculation that accompanied a scheduled reminder.
  Map<String, dynamic> toJson() => {
        'start': period.key,
        'end': isoDate(period.end),
        'income': income,
        'bills': bills,
        'subscriptions': subscriptions,
        'reserve': reserve,
        'caps': caps,
        'weekly': weekly,
        'everyday': everyday,
        'everydayCycles': everydayCycles
      };
  factory PayPlan.fromJson(Map<String, dynamic> j) => PayPlan(
      period: DateRange(DateTime.parse(j['start']), DateTime.parse(j['end'])),
      income: j['income'],
      bills: j['bills'],
      subscriptions: j['subscriptions'],
      reserve: j['reserve'],
      caps: j['caps'],
      weekly: j['weekly'],
      everyday: j['everyday'] ?? 0,
      everydayCycles: j['everydayCycles'] ?? 0);
}

class CycleReport {
  CycleReport(this.period, List<Entry> data, FoodRules rules, int weekly,
      Map<String, dynamic> choices)
      : target = weeklyAllowance(weekly, period) {
    final rows = data.where((e) => period.contains(e.when)).toList();
    hasData = rows.isNotEmpty;
    kept = rows.fold(0, (n, e) => n + e.pence);
    food = spend(rows.where(rules.matches));
    leaks = rank(rows.where((e) {
      final choice = choices[e.key];
      if (choice == Choice.need.name) return false;
      return choice == Choice.waste.name ||
          choice == Choice.want.name ||
          rules.matches(e);
    })).take(3).toList();
  }
  final DateRange period;
  final int target;
  late final int kept, food;
  late final bool hasData;
  late final List<Merchant> leaks;
}

/// Estimate once from live history, then apply to each upcoming cycle.
/// Use one monthly charge per active subscription. The "still need this"
/// answer isn't evidence that a payment stopped.
class Forecast {
  Forecast(this.settings, this.caps, this.weekly, List<Entry> data,
      FoodRules rules, DateTime now, Map<String, dynamic> choices,
      {DateRange? payPeriod, this.listedUnpaid = 0})
      : period = payPeriod ?? currentPayPeriod(settings, now) {
    // The scheduled payday this cycle belongs to; period.start is earlier
    // when pay landed early.
    final scheduled = currentPayPeriod(settings, addDays(period.end, -1)).start;
    paidEarly = period.start.isBefore(scheduled);
    final previous = DateRange(
        currentPayPeriod(settings, addDays(scheduled, -1)).start, period.start);
    final rows = data.where((e) => !e.when.isAfter(now)).toList();
    report = CycleReport(previous, rows, rules, weekly, choices);
    final since = DateTime(now.year, now.month - 11);
    final history =
        rows.where((e) => !e.when.isBefore(since) && !rules.matches(e));
    final recurring = <Entry>{};
    for (final m in rank(history)) {
      final run = m.subscription;
      if (run.isEmpty || daysBetween(run.first.when, now) > 45) continue;
      subscriptions += run.first.spent;
      recurring.addAll(run);
    }
    final billsOnly = history.where((e) => e.bill && !recurring.contains(e));
    final paid = spend(billsOnly.where((e) => period.contains(e.when)));
    bills = math.max(
        paid, spend(billsOnly.where((e) => previous.contains(e.when))));
    final paidSubscriptions =
        spend(recurring.where((e) => period.contains(e.when)));
    unpaid = bills - paid + math.max(0, subscriptions - paidSubscriptions);

    // Everyday spending: average per day over up to [everydayHistory]
    // complete cycles that lie wholly inside the imported history, so a
    // half-imported first cycle doesn't make him look frugal.
    final first = rows.isEmpty
        ? null
        : rows.map((e) => e.when).reduce((a, b) => a.isBefore(b) ? a : b);
    int days = 0, spent = 0;
    DateRange cycle = previous;
    for (int i = 0; i < everydayHistory && first != null; i++) {
      if (cycle.start.isBefore(dateOnly(first))) break;
      days += cycle.lengthInDays;
      spent += spend(rows.where((e) =>
          cycle.contains(e.when) &&
          !e.bill &&
          !recurring.contains(e) &&
          !rules.matches(e)));
      everydayCycles++;
      cycle = currentPayPeriod(settings, addDays(cycle.start, -1));
    }
    everydayPerDay = days == 0 ? 0 : spent / days;
  }

  /// Pay cycles averaged for everyday spending.
  static const int everydayHistory = 3;
  int everydayCycles = 0;
  late final double everydayPerDay;
  final PaydaySettings settings;
  final List<CategoryCap> caps;
  final int weekly;
  final DateRange period;
  late final CycleReport report;
  late final bool paidEarly;
  int subscriptions = 0;
  late final int bills, unpaid;

  /// Commitments he listed himself that are still to be paid this cycle.
  final int listedUnpaid;
  int get billsHeld => billsToHold(detected: unpaid, listed: listedUnpaid);
  late final PayPlan current = forPeriod(period);
  int get extraHeld => current.savings + billsHeld;

  PayPlan forPeriod(DateRange cycle) => PayPlan(
      period: cycle,
      income: _pence(settings.expectedIncomeForPeriod),
      bills: bills,
      subscriptions: subscriptions,
      reserve: _pence(settings.setAside),
      caps: capAllowance(caps, cycle),
      weekly: weekly,
      everyday: (everydayPerDay * cycle.lengthInDays).ceil(),
      everydayCycles: everydayCycles);
  List<PayPlan> upcoming(int count) => [
        for (final start
            in upcomingPaydays(settings, addDays(period.end, -1), count))
          forPeriod(currentPayPeriod(settings, start))
      ];
}

DateTime reminderTime(DateTime payday) =>
    DateTime(payday.year, payday.month, payday.day, 9);

/// [fundLeft] is what the emergency fund still needs; it is filled first.
String paydayMessage(PayPlan plan, String Function(double) money,
    {int fundLeft = 0}) {
  if (!plan.hasHistory) {
    return 'Payday. Kerb needs one full pay cycle of history before it suggests a savings amount.';
  }
  if (plan.savings == 0) {
    return 'No spare income planned this cycle. Check your bills and limits.';
  }
  return 'Move ${money(plan.savings / 100)} to ${savingsDestination(plan.savings, fundLeft, money)} now. Check your pay and bills first.';
}

/// Where a payday transfer goes: the emergency fund until it is full.
String savingsDestination(
    int savings, int fundLeft, String Function(double) money) {
  if (fundLeft <= 0) return 'savings';
  if (savings <= fundLeft) return 'your emergency fund';
  return 'savings (${money(fundLeft / 100)} of it fills your emergency fund)';
}

/// Rebuild future reminders when settings change. Keep delivered breakdowns
/// for a cycle, and avoid alerting twice on payday when the app resumes.
class ReminderSchedule {
  ReminderSchedule(Forecast? next, DateTime now, Map<String, dynamic> old) {
    final plans = next == null
        ? <PayPlan>[]
        : [
            // Early pay counts as payday even if Kerb only sees it days later.
            if (next.period.key == isoDate(now) || next.paidEarly) next.current,
            ...next.upcoming(4)
          ];
    for (final item in old.entries) {
      final date = DateTime.parse(item.key);
      if (!reminderTime(date).isAfter(now)) {
        if (daysBetween(date, now) < 40) records[item.key] = item.value;
      } else if (!plans.any((p) => p.period.key == item.key)) {
        cancel.add(date);
      }
    }
    for (final plan in plans) {
      final start = plan.period.start;
      if (reminderTime(start).isAfter(now)) {
        future.add(plan);
      } else if (!old.containsKey(plan.period.key)) {
        immediate = plan;
      } else {
        continue;
      }
      records[plan.period.key] = plan.toJson();
    }
  }
  final cancel = <DateTime>[];
  final future = <PayPlan>[];
  final records = <String, dynamic>{};
  PayPlan? immediate;
}
