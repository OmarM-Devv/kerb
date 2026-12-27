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

/// A payment Kerb worked out from past ones, not listed by him.
class SpottedBill {
  SpottedBill(this.key, this.name, this.pence, int usualDay,
      {this.regular = false, this.fits = const []})
      : day = fits.isEmpty || fits.any((f) => f.day == usualDay)
            ? usualDay
            : fits.first.day;

  final String key, name;
  final int pence;

  /// Day of the month.
  final int day;

  /// Paid every month, so if it's missed Kerb keeps holding it.
  final bool regular;

  /// Every due day that explains all its payments. Without one, it's assumed
  /// to leave once every cycle.
  final List<DueDay> fits;

  /// Still to pay this cycle, in pence, late ones included.
  int unpaid = 0;

  /// When it was expected, if that has passed and it wasn't seen.
  DateTime? late;

  /// When it was, or is, expected.
  late final DateTime expected;

  List<DateTime> dates(DateRange range) => range.lengthInDays <= 0
      ? const []
      : occurrences(Bill(id: '', name: '', pence: pence, day: day), range);

  /// How many times it's due in [cycle]. Usually once, but a long cycle (early
  /// December pay) can hold two, and one due by payday can miss a short one.
  int dueIn(DateRange cycle) => fits.isEmpty
      ? math.max(1, dates(cycle).length)
      : _counts(cycle, (due, _) => cycle.contains(due)).reduce(math.max);

  /// The same, with any that were due just before and leave during [cycle].
  int inCycle(DateRange cycle) => fits.isEmpty
      ? dueIn(cycle)
      : _counts(cycle,
              (due, leaves) => cycle.contains(due) || cycle.contains(leaves))
          .reduce(math.max);

  /// Only those: the pay before was already held back for them.
  int carriedInto(DateRange cycle) => fits.isEmpty
      ? 0
      : _counts(cycle,
              (due, leaves) => !cycle.contains(due) && cycle.contains(leaves))
          .reduce(math.min);

  Iterable<int> _counts(
          DateRange cycle, bool Function(DateTime due, DateTime leaves) test) =>
      fits.map((f) => occurrences(
              Bill(id: '', name: '', pence: pence, day: f.day),
              DateRange(addDays(cycle.start, -10), cycle.end))
          .where((d) => test(d, f.moves ? workingDayOnOrAfter(d) : d))
          .length);
}

/// A day of the month a payment is due on, and whether weekends and bank
/// holidays move it, as they do direct debits but not card payments.
typedef DueDay = ({int day, bool moves});

/// The due days that would put the last few payments in [run] (latest first)
/// on the day they left.
List<DueDay> _dueDays(List<Entry> run) {
  if (run.length < 3) return const [];
  final latest = run.take(6).toList();
  bool fits(DueDay f, Entry e) => occurrences(
          Bill(id: '', name: '', pence: 1, day: f.day),
          DateRange(addDays(e.when, -10), addDays(e.when, 1)))
      .any((d) => isSameDay(f.moves ? workingDayOnOrAfter(d) : d, e.when));
  return [
    for (final moves in [true, false])
      for (int day = 1; day <= 31; day++)
        if (latest.every((e) => fits((day: day, moves: moves), e)))
          (day: day, moves: moves)
  ];
}

/// Weekends move a charge by a day or two, so use its most common day.
int _usualDay(List<Entry> run) {
  final days = <int, int>{};
  for (final e in run) {
    days.update(e.when.day, (n) => n + 1, ifAbsent: () => 1);
  }
  return days.keys.reduce((a, b) => days[b]! > days[a]! ? b : a);
}

/// Two bills to one payee a month apart, before there are the three that
/// [Merchant.subscription] needs. Latest first.
List<Entry> _pairOfBills(Merchant m) {
  final bills = m.visits.where((e) => e.bill).toList()
    ..sort((a, b) => b.when.compareTo(a.when));
  if (m.key.isEmpty || bills.length != 2) return [];
  final gap = daysBetween(bills[1].when, bills[0].when);
  final near =
      (bills[0].spent - bills[1].spent).abs() * 10 <= bills[0].spent;
  return gap >= 25 && gap <= Forecast.monthlyGap && near ? bills : [];
}

/// Estimate once from live history, then apply to each upcoming cycle.
/// Payments that belong to a bill he listed are left out: the listed bill
/// counts instead. A monthly payment that doesn't come stays held back until
/// it does or he says it has stopped.
class Forecast {
  Forecast(this.settings, this.caps, this.weekly, List<Entry> data,
      FoodRules rules, DateTime now, Map<String, dynamic> choices,
      {DateRange? payPeriod,
      this.listed,
      Set<String> stillExpected = const {},
      Map<String, dynamic> stopped = const {}})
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
    // Counted under his listed bills, sent back, or no longer paid.
    final elsewhere = <Entry>{
      for (final i in returnedPayments([
        for (final e in rows) (payee: e.key, pence: e.pence, day: e.when)
      ]))
        rows[i]
    };
    final his = ListedPayments(listed?.bills ?? const []);
    for (final e in rows) {
      final day = stopped[e.key];
      final end = day is String ? parseIsoDate(day) : null;
      if ((end != null && daysBetween(e.when, end) >= 0) ||
          (!elsewhere.contains(e) && his.contains(e.key, e.spent, e.when))) {
        elsewhere.add(e);
      }
    }
    final history = rows
        .where((e) =>
            !e.when.isBefore(since) &&
            !rules.matches(e) &&
            !elsewhere.contains(e))
        .toList();
    int age(Entry e) => daysBetween(e.when, now);
    final recurring = <Entry>{};
    for (final m in rank(history)) {
      var run = m.subscription;
      if (run.isEmpty) run = _pairOfBills(m);
      if (run.isEmpty) continue;
      // A shop he happens to use monthly has other visits too.
      final regular =
          run.every((e) => e.bill) || m.visits.length <= run.length + 1;
      // Later ones that the run missed, because they came late or the price
      // went up, carry it on.
      final amount = run.first.spent;
      final later = m.visits
          .where((e) =>
              e.when.isAfter(run.first.when) &&
              (e.spent - amount).abs() * (regular ? 2 : 10) <= amount)
          .toList()
        ..sort((a, b) => b.when.compareTo(a.when));
      run = [...later, ...run];
      // The same price every week or every day is shopping, not a bill.
      if (!run.any((e) => e.bill) &&
          m.visits
                  .where((e) => (e.spent - amount).abs() * 10 <= amount)
                  .length >
              2 * run.length) {
        continue;
      }
      if (age(run.first) <= monthlyGap ||
          (regular &&
              (age(run.first) <= lateGap || stillExpected.contains(m.key)))) {
        final s = SpottedBill(m.key, m.name, run.first.spent, _usualDay(run),
            regular: regular, fits: _dueDays(run));
        _owed(s, run, now);
        _paidToday += spend(run.where((e) => isSameDay(e.when, now)));
        _monthly.add(s);
        recurring.addAll(run);
      } else if (m.visits.every((e) => age(e) > monthlyGap)) {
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
    _paidBills = spend(billsOnly.where((e) => period.contains(e.when)));
    for (final m in rank(billsOnly.where((e) => lastMonth.contains(e.when)))) {
      int paid = spend(billsOnly.where((e) =>
          e.key == m.key && period.contains(e.when)));
      final bool none = paid == 0;
      _paidToday += spend(billsOnly
          .where((e) => e.key == m.key && isSameDay(e.when, now)));
      for (final e in m.visits) {
        final s = SpottedBill(e.key, e.name, e.spent, e.when.day);
        final due = s.pence * s.inCycle(period);
        s.unpaid = math.max(0, due - paid);
        paid = math.max(0, paid - due);
        if (none) s.late = _lateDate(s, now);
        _once.add(s);
      }
    }
    unpaid = [..._monthly, ..._once].fold(0, (n, s) => n + s.unpaid);
    for (final s in [..._monthly, ..._once]) {
      s.expected = s.late ??
          s
              .dates(period)
              .where((d) => !workingDayOnOrAfter(d).isBefore(dateOnly(now)))
              .firstOrNull ??
          period.lastDay;
    }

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
  /// allows.
  static const int monthlyGap = 35;

  /// How long after the last one Kerb first takes on a late monthly payment.
  /// Once it has, it holds it until it's paid or he says it has stopped, so
  /// this only keeps ones that ended long ago from coming back.
  static const int lateGap = 45;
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
  final _monthly = <SpottedBill>[], _once = <SpottedBill>[];
  final _missed = <SpottedBill, int>{};
  late final int _paidBills;
  int _paidToday = 0;

  /// Bills that left today, listed or spotted. They were held back until then.
  int get paidToday => _paidToday + (listed?.paidTodayPence ?? 0);

  /// Bills last period's pay was held back for, that leave in this one.
  int get carried =>
      (listed?.carriedPence ?? 0) +
      _monthly.fold(0, (n, s) => n + s.pence * s.carriedInto(period));

  /// Payments Kerb spotted itself that are still to leave this cycle.
  List<SpottedBill> get expecting => [
        for (final s in [..._monthly, ..._once])
          if (s.unpaid > 0) s
      ]..sort((a, b) => a.expected.compareTo(b.expected));

  /// [expecting] as due dates, to list beside the bills he typed in.
  List<BillDue> get spotted => [
        for (final s in expecting)
          BillDue(Bill(id: 'spotted ${s.key}', name: s.name, pence: s.unpaid),
              s.expected, s.unpaid)
      ];

  /// Payments Kerb expected from past ones and hasn't seen.
  List<SpottedBill> get late =>
      expecting.where((s) => s.late != null).toList();

  /// Names of the monthly payments to keep holding if they don't come.
  Set<String> get expected => {
        for (final s in _monthly)
          if (s.regular) s.key
      };

  /// What's still to pay of a monthly payment: this cycle's, plus the last
  /// one if it was missed.
  void _owed(SpottedBill s, List<Entry> run, DateTime now) {
    DateTime? before;
    int paid = 0;
    for (final e in run) {
      if (period.contains(e.when)) {
        paid += e.spent;
      } else if (before == null || e.when.isAfter(before)) {
        before = e.when;
      }
    }
    final missed = before == null
        ? const <DateTime>[]
        : s
            .dates(DateRange(addDays(before, 15), period.start))
            .where((d) => addDays(workingDayOnOrAfter(d), billWindowDays)
                .isBefore(period.start))
            .toList();
    if (missed.isNotEmpty) _missed[s] = s.pence;
    s.unpaid = math.max(
        0, s.pence * s.inCycle(period) + (_missed[s] ?? 0) - paid);
    if (missed.isNotEmpty && paid == 0) {
      s.late = missed.last;
    } else if (paid == 0) {
      s.late = _lateDate(s, now);
    }
  }

  DateTime? _lateDate(SpottedBill s, DateTime now) {
    for (final d in s.dates(period)) {
      if (workingDayOnOrAfter(d).isBefore(dateOnly(now))) return d;
    }
    return null;
  }


  /// Still to pay this cycle, of the payments Kerb spotted itself.
  late final int unpaid;

  /// The bills he listed, for this cycle.
  final BillPlan? listed;
  int get billsHeld => unpaid + (listed?.unpaidPence ?? 0);
  int _onceIn(DateRange cycle) => cycle == period
      ? _paidBills + _once.fold(0, (n, s) => n + s.unpaid)
      : math.max(_paidBills,
          _once.fold(0, (n, s) => n + s.pence * s.inCycle(cycle)));
  int _monthlyIn(DateRange cycle) => _monthly.fold(
      0,
      (n, s) =>
          n +
          (cycle == period
              // Last period's pay was held back for one carried into this.
              ? s.pence * (s.inCycle(cycle) - s.carriedInto(cycle)) +
                  (_missed[s] ?? 0)
              : s.pence * s.dueIn(cycle)));
  int _listedIn(DateRange cycle) {
    final plan = listed;
    if (plan == null) return 0;
    if (cycle == period) return plan.cyclePence - plan.carriedPence;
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
      bills: _onceIn(cycle) + _listedIn(cycle),
      subscriptions: _monthlyIn(cycle),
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
