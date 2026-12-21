// Kerb: fixed commitments (rent, family payments, bills) and which of them
// still have to leave the account before the next payday.
//
// Pure Dart, in pence, unit-tested directly. He types every name and amount;
// nothing here moves money or talks to Monzo.
//
// An occurrence counts as paid when a payment out matches its payee keyword,
// is within 10% of the amount, and is within 3 days of the due date. One
// payment settles at most one occurrence.

import 'dart:math' as math;

import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/payday_math.dart';

enum BillSchedule {
  /// Same date each month (clamped to the month's length), moved to the
  /// working day before a weekend or bank holiday, like payday.
  monthly,
  weekly,

  /// Every 28 days from [Bill.anchor].
  fourWeekly,
}

class Bill {
  const Bill({
    required this.id,
    required this.name,
    required this.pence,
    this.schedule = BillSchedule.monthly,
    this.day = 1,
    this.anchor,
    this.keyword = "",
  });

  final String id;
  final String name;
  final int pence;
  final BillSchedule schedule;

  /// Day of the month, 1 to 31, for [BillSchedule.monthly].
  final int day;

  /// A known due date, for the weekly schedules.
  final DateTime? anchor;

  /// Part of the payee's name as Monzo shows it. Optional.
  final String keyword;

  bool get canRecognise => normaliseMerchant(keyword).isNotEmpty;

  bool get isValid =>
      name.trim().isNotEmpty &&
      pence > 0 &&
      (schedule == BillSchedule.monthly || anchor != null);

  Map<String, dynamic> toJson() => {
        "id": id,
        "name": name,
        "pence": pence,
        "schedule": schedule.name,
        "day": day,
        if (anchor != null) "anchor": isoDate(anchor!),
        if (keyword.isNotEmpty) "keyword": keyword,
      };

  static Bill? fromJson(dynamic j) {
    if (j is! Map) return null;
    final dynamic id = j["id"], name = j["name"], pence = j["pence"];
    if (id is! String || name is! String || pence is! int) return null;
    final dynamic day = j["day"];
    final Bill b = Bill(
      id: id,
      name: name,
      pence: pence,
      schedule: BillSchedule.values.firstWhere((s) => s.name == j["schedule"],
          orElse: () => BillSchedule.monthly),
      day: day is int ? day.clamp(1, 31) : 1,
      anchor: j["anchor"] is String ? parseIsoDate(j["anchor"]) : null,
      keyword: j["keyword"] is String ? j["keyword"] : "",
    );
    return b.isValid ? b : null;
  }

  /// "Monthly on day 1", "Every week from Fri 4 Dec".
  String get scheduleText => switch (schedule) {
        BillSchedule.monthly => "Monthly on day $day",
        BillSchedule.weekly => "Every week from ${formatShortDate(anchor!)}",
        BillSchedule.fourWeekly =>
          "Every 4 weeks from ${formatShortDate(anchor!)}",
      };
}

/// Due dates of [bill] inside [range], in order.
List<DateTime> occurrences(Bill bill, DateRange range) {
  final List<DateTime> out = [];
  if (bill.schedule == BillSchedule.monthly) {
    // One month either side: a due date can move back across a month end.
    DateTime month = DateTime(range.start.year, range.start.month - 1);
    final DateTime last = DateTime(range.end.year, range.end.month + 1);
    while (!month.isAfter(last)) {
      final DateTime due = paydayForMonth(
          PaydaySettings(dayOfMonth: bill.day), month.year, month.month);
      if (range.contains(due)) out.add(due);
      month = DateTime(month.year, month.month + 1);
    }
    return out;
  }
  final int step = bill.schedule == BillSchedule.weekly ? 7 : 28;
  // Dart's % is never negative, so this also works for a future anchor.
  final int offset = daysBetween(range.start, bill.anchor!) % step;
  for (DateTime due = addDays(range.start, offset);
      range.contains(due);
      due = addDays(due, step)) {
    out.add(due);
  }
  return out;
}

/// How far a payment can be from the due date and still settle it.
const int billWindowDays = 3;

/// One due date of one bill.
class BillDue {
  BillDue(this.bill, this.due);
  final Bill bill;
  final DateTime due;

  /// The payment that settled it.
  KerbTxn? payment;
  bool get paid => payment != null;
}

class BillPlan {
  BillPlan._(this.today, this.payday, this.dues);

  /// [txns] should reach back at least [billWindowDays] days before
  /// [period] starts; `budgetFetchRange` does.
  factory BillPlan(List<Bill> bills, Iterable<KerbTxn> txns, DateRange period,
      DateTime now) {
    final DateTime today = dateOnly(now);
    final DateTime overdue = addDays(today, -billWindowDays);
    final DateRange range = DateRange(
        overdue.isBefore(period.start) ? overdue : period.start, period.end);
    final List<BillDue> dues = [
      for (final Bill b in bills)
        for (final DateTime d in occurrences(b, range)) BillDue(b, d)
    ]..sort((a, b) => a.due.compareTo(b.due));

    // Closest dates first, so a payment settles the bill it belongs to.
    final List<(int, BillDue, KerbTxn)> pairs = [
      for (final BillDue d in dues)
        for (final KerbTxn t in txns)
          if (_settles(d, t)) (daysBetween(d.due, _day(t)).abs(), d, t)
    ]..sort((a, b) {
        final int gap = a.$1.compareTo(b.$1);
        return gap != 0 ? gap : a.$2.due.compareTo(b.$2.due);
      });
    final Set<String> used = {};
    for (final (_, BillDue d, KerbTxn t) in pairs) {
      if (!d.paid && used.add(t.id)) d.payment = t;
    }
    return BillPlan._(today, period.end, dues);
  }

  final DateTime today;
  final DateTime payday;

  /// Every due date from the start of the pay period to payday, in order.
  final List<BillDue> dues;

  /// Still to leave the account before payday. A bill Kerb can recognise
  /// stays here until it is paid or 3 days late; one without a payee keyword
  /// is assumed paid once its due date has passed.
  late final List<BillDue> unpaid = [
    for (final BillDue d in dues)
      if (!d.paid &&
          (!d.due.isBefore(today) ||
              (d.bill.canRecognise &&
                  daysBetween(d.due, today) <= billWindowDays)))
        d
  ];

  late final int unpaidPence = unpaid.fold(0, (n, d) => n + d.bill.pence);

  /// Null when [availablePence] (account balance less money set aside)
  /// covers every unpaid bill.
  Shortfall? shortfall(int availablePence) {
    if (unpaid.isEmpty || availablePence >= unpaidPence) return null;
    int left = availablePence;
    for (final BillDue d in unpaid) {
      left -= d.bill.pence;
      if (left < 0) return Shortfall(unpaidPence - availablePence, d);
    }
    return null;
  }
}

class Shortfall {
  const Shortfall(this.pence, this.first);
  final int pence;

  /// The first bill the money doesn't cover.
  final BillDue first;
}

DateTime _day(KerbTxn t) => dateOnly(t.date.isUtc ? t.date.toLocal() : t.date);

bool _settles(BillDue d, KerbTxn t) {
  if (t.amount >= 0 || !d.bill.canRecognise) return false;
  if (daysBetween(d.due, _day(t)).abs() > billWindowDays) return false;
  final int paid = (-t.amount * 100).round();
  if ((paid - d.bill.pence).abs() * 10 > d.bill.pence) return false;
  return " ${normaliseMerchant(t.name)} "
      .contains(normaliseMerchant(d.bill.keyword));
}

/// What to hold back for bills: the larger of what Kerb worked out from past
/// payments and what he listed, so a bill in both is never counted twice.
int billsToHold({required int detected, required int listed}) =>
    math.max(detected, listed);
