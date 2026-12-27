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

/// New pay from a date: a new job, a raise or a new payday.
class PayChange {
  const PayChange({
    required this.from,
    this.rule = PaydayRule.fixedDay,
    this.dayOfMonth = 28,
    this.incomePence = 0,
    this.firstPence = 0,
  });

  /// Paydays before this date follow the old rule; from it, the new one. A
  /// 4-weekly rule counts from this date.
  final DateTime from;
  final PaydayRule rule;

  /// 1 to 31, for [PaydayRule.fixedDay].
  final int dayOfMonth;

  /// Expected take-home pay each period. 0 means it stays the same.
  final int incomePence;

  /// The first payslip, when it differs (a part month). 0 means it doesn't.
  final int firstPence;

  PayChange copyWith(
          {DateTime? from,
          PaydayRule? rule,
          int? dayOfMonth,
          int? incomePence,
          int? firstPence}) =>
      PayChange(
          from: from ?? this.from,
          rule: rule ?? this.rule,
          dayOfMonth: dayOfMonth ?? this.dayOfMonth,
          incomePence: incomePence ?? this.incomePence,
          firstPence: firstPence ?? this.firstPence);

  Map<String, dynamic> toJson() => {
        "from": isoDate(from),
        "rule": rule.name,
        "dayOfMonth": dayOfMonth,
        "incomePence": incomePence,
        "firstPence": firstPence,
      };

  static PayChange? fromJson(dynamic j) {
    if (j is! Map) return null;
    final DateTime? from = j["from"] is String ? parseIsoDate(j["from"]) : null;
    if (from == null) return null;
    int whole(dynamic v, int fallback) => v is int ? v : fallback;
    return PayChange(
        from: from,
        rule: PaydayRule.values.firstWhere((r) => r.name == j["rule"],
            orElse: () => PaydayRule.fixedDay),
        dayOfMonth: whole(j["dayOfMonth"], 28).clamp(1, 31),
        incomePence: whole(j["incomePence"], 0),
        firstPence: whole(j["firstPence"], 0));
  }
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
    this.change,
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

  /// The next change to his pay, if he knows of one.
  final PayChange? change;

  /// These settings with [next] as the planned change (null removes it).
  PaydaySettings withChange(PayChange? next) => PaydaySettings(
        rule: rule,
        dayOfMonth: dayOfMonth,
        weekendToPreviousFriday: weekendToPreviousFriday,
        skipBankHolidays: skipBankHolidays,
        anchorDate: anchorDate,
        expectedIncome: expectedIncome,
        expectedOvertime: expectedOvertime,
        countOvertime: countOvertime,
        setAside: setAside,
        useActualIncomeIfHigher: useActualIncomeIfHigher,
        change: next,
      );

  /// The settings once [change] applies. Overtime isn't carried over to new
  /// pay: he may not have any there.
  PaydaySettings get _changed {
    final PayChange c = change!;
    final bool samePay = c.incomePence <= 0;
    return withChange(null).copyWith(
        rule: c.rule,
        dayOfMonth: c.dayOfMonth,
        anchorDate: c.rule == PaydayRule.fourWeekly ? c.from : null,
        expectedIncome: samePay ? null : c.incomePence / 100,
        expectedOvertime: samePay ? null : 0,
        countOvertime: samePay ? null : false);
  }

  /// The pay that covers [day]: these settings, or the changed ones with the
  /// one-off first payslip when that is what pays for [day]. No [change] is
  /// left in the result.
  PaydaySettings payFor(DateTime day) {
    if (change == null) return this;
    return _paysAround(this, dateOnly(day))
        .lastWhere((p) => daysBetween(p.date, day) >= 0)
        .pay;
  }

  /// Once the new pay is the regular pay, it replaces the old settings.
  PaydaySettings settled(DateTime now) {
    final PayChange? c = change;
    if (c == null || !isValid) return this;
    final DateTime start = lastPayday(this, now), first = firstNewPayday!;
    return start.isAfter(first) || (start == first && c.firstPence <= 0)
        ? _changed
        : this;
  }

  /// The first payday under the new pay.
  DateTime? get firstNewPayday =>
      change == null ? null : _firstPaydayOf(_changed, change!.from);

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
        change: change,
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
        if (change != null) "change": change!.toJson(),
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
      change: PayChange.fromJson(json["change"]),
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

/// A payday: when it was meant to be, and when weekends and bank holidays
/// move it to.
typedef _Payday = ({DateTime nominal, DateTime date});

/// Paydays under one rule near [today], in order, with enough margin either
/// side that the previous and next payday are always included.
List<_Payday> _ruleAround(PaydaySettings s, DateTime today) {
  if (s.rule == PaydayRule.fourWeekly) {
    final DateTime anchor = dateOnly(s.anchorDate!);
    final int k = (daysBetween(anchor, today) / 28).floor();
    return [
      for (int j = k - 3; j <= k + 3; j++)
        (
          nominal: addDays(anchor, 28 * j),
          date: _adjust(addDays(anchor, 28 * j), s)
        )
    ];
  }
  _Payday inMonth(DateTime m) {
    final int days = daysInMonth(m.year, m.month);
    final int day = s.rule == PaydayRule.lastWorkingDay
        ? days
        : math.min(s.dayOfMonth, days);
    return (
      nominal: DateTime(m.year, m.month, day),
      date: paydayForMonth(s, m.year, m.month)
    );
  }

  return [
    for (int offset = -3; offset <= 3; offset++)
      inMonth(DateTime(today.year, today.month + offset))
  ];
}

/// The first payday of the new rule [s] that is due on or after [from].
DateTime _firstPaydayOf(PaydaySettings s, DateTime from) =>
    _ruleAround(s, from).firstWhere((p) => !p.nominal.isBefore(from)).date;

/// Paydays near [today] and the pay that lands on each, in order. With a
/// planned change, the old rule gives the ones paid before it and the new
/// rule the ones due from it on.
List<({DateTime date, PaydaySettings pay})> _paysAround(
    PaydaySettings s, DateTime today) {
  final PayChange? c = s.change;
  if (c == null) {
    return [
      for (final _Payday p in _ruleAround(s, today)) (date: p.date, pay: s)
    ];
  }
  final PaydaySettings next = s._changed;
  final DateTime first = s.firstNewPayday!;
  final PaydaySettings firstPay = c.firstPence <= 0
      ? next
      : next.copyWith(
          expectedIncome: c.firstPence / 100,
          expectedOvertime: 0,
          countOvertime: false);
  final PaydaySettings now = s.withChange(null);
  return [
    for (final _Payday p in _ruleAround(now, today))
      if (p.date.isBefore(c.from) && p.date.isBefore(first))
        (date: p.date, pay: now),
    for (final _Payday p in _ruleAround(next, today))
      if (!p.date.isBefore(first))
        (date: p.date, pay: p.date == first ? firstPay : next),
  ];
}

/// The latest payday on or before [now]'s date.
DateTime lastPayday(PaydaySettings s, DateTime now) {
  final DateTime today = dateOnly(now);
  return _paysAround(s, today)
      .lastWhere((p) => daysBetween(p.date, today) >= 0)
      .date;
}

/// The first payday strictly after [now]'s date.
DateTime nextPayday(PaydaySettings s, DateTime now) {
  final DateTime today = dateOnly(now);
  return _paysAround(s, today)
      .firstWhere((p) => daysBetween(today, p.date) > 0)
      .date;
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
  /// when known. Planned savings are taken off until he has moved them:
  /// after that they are no longer in the balance to begin with.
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

  /// Spending today, included in [spent], without bills that left today: they
  /// were never part of the daily allowance. Negative when refunds that came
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

  /// What's left spread evenly from now to payday: the budget, but never more
  /// than the money actually there.
  double get perDayToPayday =>
      limitedByBalance ? balancePerDay! : budgetPerDay;

  /// What he can still spend today. Spending today comes off it in full, and
  /// going over leaves 0 rather than a share of tomorrow's money. A refund
  /// today is spread to payday, not all for today.
  double get safeToSpendToday =>
      math.max(0, math.min(perDayToPayday, leftForToday));

  /// What [safeToSpendToday] starts at on a later [day] of this period if
  /// nothing more is spent before it. Null from payday on: the
  /// next period's bills and savings aren't worked out yet.
  double? safeToSpendOn(DateTime day) {
    final int days = daysBetween(day, period.end);
    if (days <= 0 || days > daysLeft) return null;
    final double? b = balance;
    return _split(b == null ? _remaining : math.min(_remaining, _pence(b)), days);
  }

  /// The daily allowance as it stood at the start of today.
  double get dailyAllowanceAtStartOfToday {
    // Today's spending already left the account: add it back.
    final int today = _pence(spentToday);
    int atStart = _remaining + today;
    final double? b = balance;
    if (b != null) atStart = math.min(atStart, _pence(b) + today);
    return _perDay(atStart);
  }

  double _perDay(int pence) => _split(pence, daysLeft);

  /// Rounds down to the penny, so "safe" never overstates.
  static double _split(int pence, int days) =>
      pence <= 0 ? 0 : pence ~/ days / 100;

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
/// after [today]. Pay on or before the payday before it was for that one.
DateTime? _earlyPayFor(DateTime payday, PaydaySettings settings,
    Iterable<KerbTxn> txns, DateTime today) {
  final double threshold = settings.payFor(payday).expectedIncome / 2;
  final DateTime previous = lastPayday(settings, addDays(payday, -1));
  if (threshold <= 0) return null;
  DateTime? first;
  for (final KerbTxn t in txns) {
    if (t.isTransfer || t.incomeCategory == false || t.amount < threshold) {
      continue;
    }
    final DateTime d = dateOnly(t.date.isUtc ? t.date.toLocal() : t.date);
    final int before = daysBetween(d, payday);
    if (before <= 0 || before > earlyPayWindowDays) continue;
    if (d.isAfter(today) || !d.isAfter(previous)) continue;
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

/// How long before the pay period a purchase can be for money back on it to
/// count as a refund.
const int refundWindowDays = 35;

/// Transactions to load so [budgetPayPeriod] can see early pay, and refunds
/// can be matched to what they were for.
DateRange budgetFetchRange(PaydaySettings s, DateTime now) {
  final DateRange scheduled = currentPayPeriod(s, now);
  // Pay that lands early starts the period sooner, and its refunds look back
  // from there.
  return DateRange(
      addDays(scheduled.start, -refundWindowDays - earlyPayWindowDays),
      nextPayday(s, scheduled.end));
}

String _payee(KerbTxn t) {
  final String name = normaliseMerchant(t.name);
  return name.isEmpty ? "#${t.categoryPk}" : name;
}

/// Pure safe-to-spend calculation from [txns] (any range covering the period;
/// transactions outside the period are ignored). [heldPence] is bills still to
/// pay plus planned savings.
SafeToSpend computeSafeToSpend(
    PaydaySettings settings, Iterable<KerbTxn> txns, DateTime now,
    {int heldPence = 0, LastBalance? balance, int? billsToday, int? carried}) {
  final DateTime today = dateOnly(now);
  final DateRange period = budgetPayPeriod(settings, txns, today);
  // Early pay starts the period before its payday, so ask about the end.
  final PaydaySettings s = settings.payFor(addDays(period.end, -1));
  // Money back counts as a refund only up to what was spent at that payee, so
  // a gift or an unrecognised salary never looks like less spending. The same
  // purchases count however much history the caller loaded.
  // In order, so money back never uses up a purchase made after it.
  final DateRange window = DateRange(
      addDays(period.start, -refundWindowDays), period.end);
  final List<KerbTxn> ordered = [
    for (final KerbTxn t in txns)
      if (!t.isTransfer && window.contains(t.date)) t
  ]..sort((a, b) {
      final int days = daysBetween(b.date.toLocal(), a.date.toLocal());
      return days != 0 ? days : a.pence.compareTo(b.pence);
    });
  final Map<String, int> refundable = {};
  final Map<KerbTxn, int> refunds = Map.identity();
  for (final KerbTxn t in ordered) {
    final String payee = _payee(t);
    final int open = refundable[payee] ?? 0;
    if (t.pence < 0) {
      refundable[payee] = open - t.pence;
    } else if (t.incomeCategory == false) {
      final int refund = math.min(t.pence, open);
      refunds[t] = refund;
      refundable[payee] = open - refund;
    }
  }
  int net = 0, netToday = 0, received = 0;
  for (final KerbTxn t in txns) {
    if (t.isTransfer || !period.contains(t.date)) continue;
    int spend = -t.pence;
    if (t.pence > 0) {
      final int refund = refunds[t] ?? 0;
      received += t.pence - refund;
      spend = -refund;
    }
    net += spend;
    if (isSameDay(t.date.isUtc ? t.date.toLocal() : t.date, today)) {
      netToday += spend;
    }
  }
  // Bills that left today were held back until then.
  netToday -= billsToday ?? balance?.billsToday ?? 0;
  final int spent = math.max(0, net);
  final int spentToday = spent - math.max(0, net - netToday);
  final double actualIncome = received / 100;
  final int aside = _pence(s.setAside) + heldPence;
  final double expected = s.expectedIncomeForPeriod;
  final double income = s.useActualIncomeIfHigher && actualIncome > expected
      ? actualIncome
      : expected;
  final int saved =
      math.max(0, math.min(balance?.savedAlready ?? 0, heldPence));
  return SafeToSpend(
    period: period,
    today: today,
    daysLeft: daysLeftIncludingToday(period, today),
    expectedIncome: expected,
    actualIncome: actualIncome,
    income: income,
    setAside: (aside - (carried ?? balance?.carried ?? 0)) / 100,
    spent: spent / 100,
    spentToday: spentToday / 100,
    balance: balance == null
        ? null
        : (balance.availablePence(txns) - aside + saved) / 100,
  );
}
