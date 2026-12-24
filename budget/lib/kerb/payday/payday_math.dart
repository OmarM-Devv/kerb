// Kerb: payday-to-payday budget maths. Pure Dart, unit-tested directly.
//
// The current pay period is [last payday, next payday). On payday itself the
// new period has started. "Days left" counts today and excludes payday, so on
// the day before payday there is 1 day left.
//
//   safe to spend today = (income for the period
//                          - money kept aside
//                          - spent so far this period)
//                         / days left including today
//
// Spending is expenses (negative amounts that are not transfers) less refunds
// from the same payee. All sums are in whole pence.

import 'dart:math' as math;

import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';

enum PaydayRule {
  /// Same date each month (clamped to the month's length).
  fixedDay,

  /// Last Monday to Friday of the month.
  lastWorkingDay,

  /// Every 28 days from an anchor payday.
  fourWeekly,
}

class PaydaySettings {
  const PaydaySettings({
    this.rule = PaydayRule.fixedDay,
    this.dayOfMonth = 28,
    this.weekendToPreviousFriday = true,
    this.skipBankHolidays = true,
    this.anchorDate,
    this.expectedIncome = 0,
    this.expectedOvertime = 0,
    this.countOvertime = false,
    this.setAside = 0,
    this.useActualIncomeIfHigher = false,
  });

  final PaydayRule rule;

  /// 1 to 31, for [PaydayRule.fixedDay].
  final int dayOfMonth;

  /// "If payday is a weekend, paid the Friday before" (fixed day and
  /// 4-weekly). Default on.
  final bool weekendToPreviousFriday;

  /// Treat England & Wales bank holidays as non-working days: paid the
  /// working day before.
  final bool skipBankHolidays;

  /// A known payday, for [PaydayRule.fourWeekly].
  final DateTime? anchorDate;

  /// Expected base take-home pay per period.
  final double expectedIncome;

  /// Expected overtime per period (not guaranteed).
  final double expectedOvertime;

  /// Count [expectedOvertime] in safe-to-spend. Default off.
  final bool countOvertime;

  /// Money kept aside each period (bills, savings).
  final double setAside;

  /// When income actually received this period beats the expectation, use it.
  final bool useActualIncomeIfHigher;

  bool get isValid =>
      rule != PaydayRule.fourWeekly || anchorDate != null;

  /// Enough to show a budget on the home screen.
  bool get isConfigured => isValid && expectedIncome > 0;

  double get expectedIncomeForPeriod =>
      expectedIncome + (countOvertime ? expectedOvertime : 0);

  PaydaySettings copyWith({
    PaydayRule? rule,
    int? dayOfMonth,
    bool? weekendToPreviousFriday,
    bool? skipBankHolidays,
    DateTime? anchorDate,
    double? expectedIncome,
    double? expectedOvertime,
    bool? countOvertime,
    double? setAside,
    bool? useActualIncomeIfHigher,
  }) =>
      PaydaySettings(
        rule: rule ?? this.rule,
        dayOfMonth: dayOfMonth ?? this.dayOfMonth,
        weekendToPreviousFriday:
            weekendToPreviousFriday ?? this.weekendToPreviousFriday,
        skipBankHolidays: skipBankHolidays ?? this.skipBankHolidays,
        anchorDate: anchorDate ?? this.anchorDate,
        expectedIncome: expectedIncome ?? this.expectedIncome,
        expectedOvertime: expectedOvertime ?? this.expectedOvertime,
        countOvertime: countOvertime ?? this.countOvertime,
        setAside: setAside ?? this.setAside,
        useActualIncomeIfHigher:
            useActualIncomeIfHigher ?? this.useActualIncomeIfHigher,
      );

  Map<String, dynamic> toJson() => {
        "rule": rule.name,
        "dayOfMonth": dayOfMonth,
        "weekendToPreviousFriday": weekendToPreviousFriday,
        "skipBankHolidays": skipBankHolidays,
        "anchorDate": anchorDate == null ? null : isoDate(anchorDate!),
        "expectedIncome": expectedIncome,
        "expectedOvertime": expectedOvertime,
        "countOvertime": countOvertime,
        "setAside": setAside,
        "useActualIncomeIfHigher": useActualIncomeIfHigher,
      };

  static PaydaySettings fromJson(Map<String, dynamic> json) {
    double num0(dynamic v) => v is num ? v.toDouble() : 0;
    const PaydaySettings d = PaydaySettings();
    return PaydaySettings(
      rule: PaydayRule.values.firstWhere((r) => r.name == json["rule"],
          orElse: () => d.rule),
      dayOfMonth: json["dayOfMonth"] is int
          ? (json["dayOfMonth"] as int).clamp(1, 31)
          : d.dayOfMonth,
      weekendToPreviousFriday:
          json["weekendToPreviousFriday"] as bool? ?? d.weekendToPreviousFriday,
      skipBankHolidays: json["skipBankHolidays"] as bool? ?? d.skipBankHolidays,
      anchorDate: parseIsoDate(json["anchorDate"] as String?),
      expectedIncome: num0(json["expectedIncome"]),
      expectedOvertime: num0(json["expectedOvertime"]),
      countOvertime: json["countOvertime"] as bool? ?? d.countOvertime,
      setAside: num0(json["setAside"]),
      useActualIncomeIfHigher:
          json["useActualIncomeIfHigher"] as bool? ?? d.useActualIncomeIfHigher,
    );
  }
}

bool _isNonWorkingDay(DateTime d, bool skipBankHolidays) =>
    isWeekend(d) || (skipBankHolidays && isEnglandWalesBankHoliday(d));

/// The working day before [d] (weekends, and bank holidays when asked, skipped).
DateTime previousWorkingDay(DateTime d, {bool skipBankHolidays = true}) {
  DateTime p = addDays(d, -1);
  while (_isNonWorkingDay(p, skipBankHolidays)) {
    p = addDays(p, -1);
  }
  return p;
}

/// [d], or the next working day when it's a weekend or bank holiday. Direct
/// debits and standing orders due on such a day leave the account then.
DateTime workingDayOnOrAfter(DateTime d) {
  DateTime n = dateOnly(d);
  while (_isNonWorkingDay(n, true)) {
    n = addDays(n, 1);
  }
  return n;
}

/// Applies the weekend / bank holiday rules to a nominal payday.
DateTime _adjust(DateTime nominal, PaydaySettings s) {
  final bool weekendMove = s.weekendToPreviousFriday && isWeekend(nominal);
  final bool holidayMove =
      s.skipBankHolidays && isEnglandWalesBankHoliday(nominal);
  if (!weekendMove && !holidayMove) return nominal;
  return previousWorkingDay(nominal, skipBankHolidays: s.skipBankHolidays);
}

/// Last Monday-to-Friday of the month (skipping bank holidays when asked).
DateTime lastWorkingDayOfMonth(int year, int month,
    {bool skipBankHolidays = true}) {
  DateTime d = DateTime(year, month, daysInMonth(year, month));
  while (_isNonWorkingDay(d, skipBankHolidays)) {
    d = addDays(d, -1);
  }
  return d;
}

/// The payday that belongs to [year]/[month] under a monthly rule.
DateTime paydayForMonth(PaydaySettings s, int year, int month) {
  // Normalise month overflow (month 13 -> January next year).
  final DateTime first = DateTime(year, month, 1);
  switch (s.rule) {
    case PaydayRule.lastWorkingDay:
      return lastWorkingDayOfMonth(first.year, first.month,
          skipBankHolidays: s.skipBankHolidays);
    case PaydayRule.fixedDay:
    case PaydayRule.fourWeekly:
      final int day =
          math.min(s.dayOfMonth.clamp(1, 31), daysInMonth(first.year, first.month));
      return _adjust(DateTime(first.year, first.month, day), s);
  }
}

/// Paydays near [today], sorted, with enough margin either side that the
/// previous and next payday are always included.
List<DateTime> _paydaysAround(PaydaySettings s, DateTime today) {
  final List<DateTime> out = [];
  if (s.rule == PaydayRule.fourWeekly) {
    final DateTime anchor = dateOnly(s.anchorDate!);
    final int k = (daysBetween(anchor, today) / 28).floor();
    for (int j = k - 2; j <= k + 2; j++) {
      out.add(_adjust(addDays(anchor, 28 * j), s));
    }
  } else {
    for (int offset = -2; offset <= 2; offset++) {
      out.add(paydayForMonth(s, today.year, today.month + offset));
    }
  }
  out.sort();
  return out;
}

/// The latest payday on or before [now]'s date.
DateTime lastPayday(PaydaySettings s, DateTime now) {
  final DateTime today = dateOnly(now);
  return _paydaysAround(s, today)
      .lastWhere((p) => daysBetween(p, today) >= 0);
}

/// The first payday strictly after [now]'s date.
DateTime nextPayday(PaydaySettings s, DateTime now) {
  final DateTime today = dateOnly(now);
  return _paydaysAround(s, today).firstWhere((p) => daysBetween(today, p) > 0);
}

/// [last payday, next payday).
DateRange currentPayPeriod(PaydaySettings s, DateTime now) =>
    DateRange(lastPayday(s, now), nextPayday(s, now));

/// The next [count] paydays after [now].
List<DateTime> upcomingPaydays(PaydaySettings s, DateTime now, int count) {
  final List<DateTime> out = [];
  DateTime cursor = dateOnly(now);
  for (int i = 0; i < count; i++) {
    cursor = nextPayday(s, cursor);
    out.add(cursor);
  }
  return out;
}

/// Days left in the period, counting today and not counting payday.
/// Always at least 1 inside the period.
int daysLeftIncludingToday(DateRange period, DateTime now) =>
    math.max(1, daysBetween(now, period.end));

class SafeToSpend {
  const SafeToSpend({
    required this.period,
    required this.today,
    required this.daysLeft,
    required this.expectedIncome,
    required this.actualIncome,
    required this.income,
    required this.setAside,
    required this.spent,
    required this.spentToday,
    this.balance,
  });

  /// Money in the Monzo account now, less money kept aside and unpaid bills,
  /// when known. Planned savings are not taken off: the budget already leaves
  /// them out, and taking them off here again after he has moved them to a
  /// pot would count them twice.
  final double? balance;

  final DateRange period;
  final DateTime today;

  /// Including today, excluding payday.
  final int daysLeft;

  /// Base pay (+ overtime when counted).
  final double expectedIncome;

  /// Income received so far this period, not counting refunds.
  final double actualIncome;

  /// The income the budget uses.
  final double income;
  final double setAside;

  /// Spending so far this period less refunds (positive pounds).
  final double spent;

  /// Spending today, included in [spent]. Negative when refunds that came
  /// in today are more than today's spending.
  final double spentToday;

  DateTime get nextPayday => period.end;

  /// What can be spent this period in total.
  double get budget => (_pence(income) - _pence(setAside)) / 100;

  double get remaining => _remaining / 100;
  int get _remaining => _pence(budget) - _pence(spent);

  bool get isOverspent => _remaining < 0;

  /// Over the period budget by this much (0 when not overspent).
  double get overBy => isOverspent ? -remaining : 0;

  /// The budget alone, ignoring the balance.
  double get budgetPerDay => _perDay(_remaining);

  /// What the account balance alone allows per day, when known.
  double? get balancePerDay {
    final double? b = balance;
    return b == null ? null : _perDay(_pence(b));
  }

  /// True when there's less money in the account than the budget assumes
  /// (spending from savings or another account, pay short, bills taken).
  bool get limitedByBalance {
    final double? b = balancePerDay;
    return b != null && b < budgetPerDay;
  }

  /// Safe to spend per day from now to payday, recomputed as he spends: the
  /// budget, but never more than the money actually there.
  double get safeToSpendToday =>
      limitedByBalance ? balancePerDay! : budgetPerDay;

  /// The daily allowance as it stood at the start of today.
  double get dailyAllowanceAtStartOfToday {
    // Today's spending already left the account: add it back.
    final int today = _pence(spentToday);
    int atStart = _remaining + today;
    final double? b = balance;
    if (b != null) atStart = math.min(atStart, _pence(b) + today);
    return _perDay(atStart);
  }

  /// Rounds down to the penny, so "safe" never overstates.
  double _perDay(int pence) => pence <= 0 ? 0 : pence ~/ daysLeft / 100;

  /// Today's allowance minus what was spent today (negative when over today).
  double get leftForToday =>
      (_pence(dailyAllowanceAtStartOfToday) - _pence(spentToday)) / 100;
}

int _pence(double v) => (v * 100).round();

/// How early pay can land before the scheduled payday and still count as
/// that payday's pay (Christmas, bank holidays, employers paying on Friday).
const int earlyPayWindowDays = 10;

/// The date pay for [payday] actually landed, if it came early: the first
/// income of at least half the expected base pay, in an income category (not
/// a gift in Transfers), in the [earlyPayWindowDays] before [payday], and not
/// after [today].
DateTime? _earlyPayFor(DateTime payday, PaydaySettings s,
    Iterable<KerbTxn> txns, DateTime today) {
  final double threshold = s.expectedIncome / 2;
  if (threshold <= 0) return null;
  DateTime? first;
  for (final KerbTxn t in txns) {
    if (t.isTransfer || t.incomeCategory == false || t.amount < threshold) {
      continue;
    }
    final DateTime d = dateOnly(t.date.isUtc ? t.date.toLocal() : t.date);
    final int before = daysBetween(d, payday);
    if (before <= 0 || before > earlyPayWindowDays) continue;
    if (d.isAfter(today)) continue;
    if (first == null || d.isBefore(first)) first = d;
  }
  return first;
}

/// The pay period the budget should use: the scheduled one, except that it
/// starts on the day pay actually landed when it came early. Without this, an
/// early December pay was budgeted as if it arrived on the scheduled date,
/// so spending from it before then was charged to the old period.
DateRange budgetPayPeriod(
    PaydaySettings s, Iterable<KerbTxn> txns, DateTime now) {
  final DateTime today = dateOnly(now);
  final DateRange scheduled = currentPayPeriod(s, today);
  final DateTime? nextEarly = _earlyPayFor(scheduled.end, s, txns, today);
  if (nextEarly != null) {
    return DateRange(nextEarly, nextPayday(s, scheduled.end));
  }
  final DateTime? thisEarly = _earlyPayFor(scheduled.start, s, txns, today);
  if (thisEarly != null) return DateRange(thisEarly, scheduled.end);
  return scheduled;
}

/// Transactions to load so [budgetPayPeriod] can see early pay.
DateRange budgetFetchRange(PaydaySettings s, DateTime now) {
  final DateRange scheduled = currentPayPeriod(s, now);
  return DateRange(addDays(scheduled.start, -earlyPayWindowDays),
      nextPayday(s, scheduled.end));
}

String _payee(KerbTxn t) {
  final String name = normaliseMerchant(t.name);
  return name.isEmpty ? "#${t.categoryPk}" : name;
}

/// Pure safe-to-spend calculation from [txns] (any range covering the period;
/// transactions outside the period are ignored). [heldPence] is bills still to
/// pay plus planned savings; [LastBalance.plannedSavings] says how much of it
/// is savings.
SafeToSpend computeSafeToSpend(
    PaydaySettings s, Iterable<KerbTxn> txns, DateTime now,
    {int heldPence = 0, LastBalance? balance}) {
  final DateTime today = dateOnly(now);
  final DateRange period = budgetPayPeriod(s, txns, today);
  // Money back counts as a refund only up to what was spent at that payee, so
  // a gift or an unrecognised salary never looks like less spending.
  final Map<String, int> refundable = {};
  for (final KerbTxn t in txns) {
    if (t.isTransfer || t.pence >= 0) continue;
    refundable.update(_payee(t), (n) => n - t.pence, ifAbsent: () => -t.pence);
  }
  int net = 0, netToday = 0, received = 0;
  for (final KerbTxn t in txns) {
    if (t.isTransfer || !period.contains(t.date)) continue;
    int spend = -t.pence;
    if (t.pence > 0) {
      final int refund = t.incomeCategory == false
          ? math.min(t.pence, refundable[_payee(t)] ?? 0)
          : 0;
      if (refund > 0) refundable.update(_payee(t), (n) => n - refund);
      received += t.pence - refund;
      spend = -refund;
    }
    net += spend;
    if (isSameDay(t.date.isUtc ? t.date.toLocal() : t.date, today)) {
      netToday += spend;
    }
  }
  final int spent = math.max(0, net);
  final int spentToday = spent - math.max(0, net - netToday);
  final double actualIncome = received / 100;
  final int aside = _pence(s.setAside) + heldPence;
  final double expected = s.expectedIncomeForPeriod;
  final double income = s.useActualIncomeIfHigher && actualIncome > expected
      ? actualIncome
      : expected;
  final int savings =
      math.max(0, math.min(balance?.plannedSavings ?? 0, heldPence));
  return SafeToSpend(
    period: period,
    today: today,
    daysLeft: daysLeftIncludingToday(period, today),
    expectedIncome: expected,
    actualIncome: actualIncome,
    income: income,
    setAside: aside / 100,
    spent: spent / 100,
    spentToday: spentToday / 100,
    balance: balance == null
        ? null
        : (balance.availablePence(txns) - aside + savings) / 100,
  );
}
