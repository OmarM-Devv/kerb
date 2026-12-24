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

/// A payment Kerb expects every month, worked out from past ones.
class _Monthly {
  _Monthly(this.pence, this.day);

  /// Weekends move a charge by a day or two, so use its most common day.
  factory _Monthly.from(List<Entry> run) {
    final days = <int, int>{};
    for (final e in run) {
      days.update(e.when.day, (n) => n + 1, ifAbsent: () => 1);
    }
    final day = days.keys.reduce((a, b) => days[b]! > days[a]! ? b : a);
    return _Monthly(run.first.spent, day);
  }
  final int pence, day;

  /// Usually once, but a long cycle (early December pay) can hold two.
  int inCycle(DateRange cycle) =>
      pence *
      math.max(
          1,
          occurrences(Bill(id: '', name: '', pence: pence, day: day), cycle)
              .length);
}

int _due(List<_Monthly> charges, DateRange cycle) =>
    charges.fold(0, (n, c) => n + c.inCycle(cycle));

/// Estimate once from live history, then apply to each upcoming cycle.
/// Payments that belong to a bill he listed are left out: the listed bill
/// counts instead. The "still need this" answer isn't evidence that a payment
/// stopped, but [monthlyGap] days without one is.
class Forecast {
  Forecast(this.settings, this.caps, this.weekly, List<Entry> data,
      FoodRules rules, DateTime now, Map<String, dynamic> choices,
      {DateRange? payPeriod, this.listed})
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
    // Counted under his listed bills, or no longer paid.
    final elsewhere = <Entry>{};
    final his = ListedPayments(listed?.bills ?? const []);
    for (final e in rows) {
      if (his.contains(e.key, e.spent, e.when)) elsewhere.add(e);
    }
    bool stopped(Iterable<Entry> visits) =>
        visits.every((e) => daysBetween(e.when, now) > monthlyGap);
    final history = rows
        .where((e) =>
            !e.when.isBefore(since) &&
            !rules.matches(e) &&
            !elsewhere.contains(e))
        .toList();
    final recurring = <Entry>{};
    for (final m in rank(history)) {
      final run = m.subscription;
      if (run.isEmpty) continue;
      if (daysBetween(run.first.when, now) <= monthlyGap) {
        _subscriptions.add(_Monthly.from(run));
        recurring.addAll(run);
      } else if (stopped(m.visits)) {
        elsewhere.addAll(run);
      }
    }
    final billsOnly = history
        .where((e) =>
            e.bill && !recurring.contains(e) && !elsewhere.contains(e))
        .toList();
    // A month back, when early pay cut the last cycle short.
    final lastMonth = paidEarly
        ? DateRange(
            DateTime(
                period.start.year, period.start.month - 1, period.start.day),
            period.start)
        : previous;
    for (final e in billsOnly.where((e) => lastMonth.contains(e.when))) {
      if (!stopped(billsOnly.where((o) => o.key == e.key))) {
        _bills.add(_Monthly(e.spent, e.when.day));
      }
    }
    _paidBills = spend(billsOnly.where((e) => period.contains(e.when)));
    final paidSubscriptions =
        spend(recurring.where((e) => period.contains(e.when)));
    unpaid = _billsIn(period) -
        _paidBills +
        math.max(0, _due(_subscriptions, period) - paidSubscriptions);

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
          !elsewhere.contains(e) &&
          !rules.matches(e)));
      everydayCycles++;
      cycle = currentPayPeriod(settings, addDays(cycle.start, -1));
    }
    _everydaySpent = spent;
    _everydayDays = days;
  }

  /// Pay cycles averaged for everyday spending.
  static const int everydayHistory = 3;

  /// The longest gap between two monthly charges, as [Merchant.subscription]
  /// allows. After it, a payment has stopped.
  static const int monthlyGap = 35;
  int everydayCycles = 0;
  late final int _everydaySpent, _everydayDays;

  /// Everyday spending at the average daily rate, rounded up to the penny.
  int _everydayIn(DateRange cycle) => _everydayDays == 0
      ? 0
      : (_everydaySpent * cycle.lengthInDays + _everydayDays - 1) ~/
          _everydayDays;
  final PaydaySettings settings;
  final List<CategoryCap> caps;
  final int weekly;
  final DateRange period;
  late final CycleReport report;
  late final bool paidEarly;
  final _subscriptions = <_Monthly>[], _bills = <_Monthly>[];
  late final int _paidBills;

  /// Still to pay this cycle, of the payments Kerb spotted itself.
  late final int unpaid;

  /// The bills he listed, for this cycle.
  final BillPlan? listed;
  int get billsHeld => unpaid + (listed?.unpaidPence ?? 0);
  int _billsIn(DateRange cycle) => math.max(_paidBills, _due(_bills, cycle));
  int _listedIn(DateRange cycle) {
    final plan = listed;
    if (plan == null) return 0;
    if (cycle == period) return plan.cyclePence;
    return plan.bills
        .fold(0, (n, b) => n + b.pence * occurrences(b, cycle).length);
  }

  late final PayPlan current = forPeriod(period);
  int get extraHeld => current.savings + billsHeld;

  PayPlan forPeriod(DateRange cycle) => PayPlan(
      period: cycle,
      income: _pence(settings
          .payFor(addDays(cycle.end, -1))
          .expectedIncomeForPeriod),
      bills: _billsIn(cycle) + _listedIn(cycle),
      subscriptions: _due(_subscriptions, cycle),
      reserve: _pence(settings.setAside),
      caps: capAllowance(caps, cycle),
      weekly: weekly,
      everyday: _everydayIn(cycle),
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
