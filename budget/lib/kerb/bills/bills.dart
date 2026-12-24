// Kerb: fixed commitments (rent, family payments, bills) and which of them
// still have to leave the account before the next payday.
//
// Pure Dart, in pence, unit-tested directly. He types every name and amount;
// nothing here moves money or talks to Monzo.
//
// An occurrence counts as paid when a payment out has its payee, is within 10%
// of the amount, and is no more than 3 days early. A bill without a payee
// keyword also counts as paid by the exact amount within 3 days of the due
// date. One payment settles at most one occurrence. Until then it stays held
// back, however late, unless he marks it paid.

import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/payday_math.dart';

enum BillSchedule {
  /// Same date each month (clamped to the month's length).
  monthly,
  weekly,

  /// Every 28 days from [Bill.anchor].
  fourWeekly,

  /// A one-off cost, such as a deposit, on [Bill.anchor].
  once,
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
    this.start,
    this.end,
    this.added,
    this.dismissed = const {},
  });

  final String id;
  final String name;
  final int pence;
  final BillSchedule schedule;

  /// Day of the month, 1 to 31, for [BillSchedule.monthly].
  final int day;

  /// A known due date, for every schedule but monthly.
  final DateTime? anchor;

  /// Part of the payee's name as Monzo shows it. Optional.
  final String keyword;

  /// The first and last dates it can fall due. Null means no limit.
  final DateTime? start, end;

  /// When he listed it. Earlier due dates are not chased, since Kerb doesn't
  /// know whether they were paid. Null for bills saved before Kerb kept this.
  final DateTime? added;

  /// Due dates (ISO) he marked as paid himself.
  final Set<String> dismissed;

  /// The first due date to chase.
  DateTime? get chasedFrom => schedule == BillSchedule.once ? anchor : added;

  Bill copyWith({DateTime? added, Set<String>? dismissed}) => Bill(
      id: id,
      name: name,
      pence: pence,
      schedule: schedule,
      day: day,
      anchor: anchor,
      keyword: keyword,
      start: start,
      end: end,
      added: added ?? this.added,
      dismissed: dismissed ?? this.dismissed);

  bool get canRecognise => normaliseMerchant(keyword).isNotEmpty;

  bool get isValid =>
      name.trim().isNotEmpty &&
      pence > 0 &&
      (schedule == BillSchedule.monthly || anchor != null) &&
      (start == null || end == null || !end!.isBefore(start!));

  Map<String, dynamic> toJson() => {
        "id": id,
        "name": name,
        "pence": pence,
        "schedule": schedule.name,
        "day": day,
        if (anchor != null) "anchor": isoDate(anchor!),
        if (keyword.isNotEmpty) "keyword": keyword,
        if (start != null) "start": isoDate(start!),
        if (end != null) "end": isoDate(end!),
        if (added != null) "added": isoDate(added!),
        if (dismissed.isNotEmpty) "dismissed": dismissed.toList(),
      };

  static Bill? fromJson(dynamic j) {
    if (j is! Map) return null;
    final dynamic id = j["id"], name = j["name"], pence = j["pence"];
    if (id is! String || name is! String || pence is! int) return null;
    DateTime? date(String k) => j[k] is String ? parseIsoDate(j[k]) : null;
    final dynamic day = j["day"], dismissed = j["dismissed"];
    final Bill b = Bill(
      id: id,
      name: name,
      pence: pence,
      schedule: BillSchedule.values.firstWhere((s) => s.name == j["schedule"],
          orElse: () => BillSchedule.monthly),
      day: day is int ? day.clamp(1, 31) : 1,
      anchor: date("anchor"),
      keyword: j["keyword"] is String ? j["keyword"] : "",
      start: date("start"),
      end: date("end"),
      added: date("added"),
      dismissed: dismissed is List ? dismissed.whereType<String>().toSet() : {},
    );
    return b.isValid ? b : null;
  }

  /// "Monthly on day 1, until Wed 31 Mar", "Every week from Fri 4 Dec".
  String get scheduleText =>
      _repeats +
      (start == null ? "" : ", starting ${formatShortDate(start!)}") +
      (end == null ? "" : ", until ${formatShortDate(end!)}");

  String get _repeats => switch (schedule) {
        BillSchedule.monthly => "Monthly on day $day",
        BillSchedule.weekly => "Every week from ${formatShortDate(anchor!)}",
        BillSchedule.fourWeekly =>
          "Every 4 weeks from ${formatShortDate(anchor!)}",
        BillSchedule.once => "Once on ${formatShortDate(anchor!)}",
      };
}

/// Due dates of [bill] inside [range], in order. These are the dates he typed:
/// one on a weekend or bank holiday is still due then, though it usually
/// leaves the account on the next working day.
List<DateTime> occurrences(Bill bill, DateRange range) {
  final DateTime? first = bill.start, last = bill.end;
  return [
    for (final DateTime d in _repeating(bill, range))
      if ((first == null || !d.isBefore(first)) &&
          (last == null || !d.isAfter(last)))
        d
  ];
}

List<DateTime> _repeating(Bill bill, DateRange range) {
  final List<DateTime> out = [];
  if (bill.schedule == BillSchedule.once) {
    return [if (range.contains(bill.anchor!)) bill.anchor!];
  }
  if (bill.schedule == BillSchedule.monthly) {
    DateTime month = DateTime(range.start.year, range.start.month);
    while (month.isBefore(range.end)) {
      final int days = daysInMonth(month.year, month.month);
      final DateTime due = DateTime(
          month.year, month.month, bill.day < days ? bill.day : days);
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

/// How far a payment can be from the working day a bill is due on.
const int billWindowDays = 3;

/// When a payment due on [due] is expected to leave: 3 days either side,
/// stretched over a weekend or bank holiday.
DateRange _window(DateTime due) {
  final DateTime after = workingDayOnOrAfter(due);
  final DateTime before = after == due ? due : previousWorkingDay(due);
  return DateRange(
      addDays(before, -billWindowDays), addDays(after, billWindowDays + 1));
}

/// One due date of one bill.
class BillDue {
  BillDue(this.bill, this.due);
  final Bill bill;
  final DateTime due;

  /// The payment that settled it.
  KerbTxn? payment;
  bool get paid => payment != null;

  /// He marked it paid himself.
  bool get dismissed => bill.dismissed.contains(isoDate(due));
  bool get settled => paid || dismissed;

  /// Should have left the account by [today].
  bool lateOn(DateTime today) =>
      !settled && workingDayOnOrAfter(due).isBefore(dateOnly(today));
}

class BillPlan {
  BillPlan._(this.bills, this.today, this.payday, this.dues, this.cyclePence);

  /// [txns] should start at [historyFrom] so late bills from earlier pay
  /// periods can be seen as paid.
  factory BillPlan(List<Bill> bills, Iterable<KerbTxn> txns, DateRange period,
      DateTime now) {
    final List<KerbTxn> out = [
      for (final KerbTxn t in txns)
        if (t.pence < 0) t
    ];
    DateTime? history;
    for (final KerbTxn t in txns) {
      if (history == null || _day(t).isBefore(history)) history = _day(t);
    }
    final List<BillDue> dues = [];
    final List<(int, int, BillDue, KerbTxn)> pairs = [];
    for (final Bill b in bills) {
      // Late bills from before this period are only chased where his history
      // could show they were paid.
      DateTime from = b.chasedFrom ?? period.start;
      if (history == null || history.isAfter(from)) {
        from = history ?? period.start;
      }
      if (from.isAfter(period.start)) from = period.start;
      final List<BillDue> own = [
        for (final DateTime d in occurrences(b, DateRange(from, period.end)))
          BillDue(b, d)
      ];
      dues.addAll(own);
      for (final KerbTxn t in out) {
        final bool payee = _isPayee(b, normaliseMerchant(t.name));
        final bool fits = payee
            ? _nearAmount(b, -t.pence)
            : !b.canRecognise && -t.pence == b.pence;
        if (!fits) continue;
        for (final BillDue d in own) {
          final DateRange window = _window(d.due);
          if (payee
              ? !_day(t).isBefore(window.start)
              : window.contains(_day(t))) {
            pairs.add(
                (payee ? 0 : 1, daysBetween(d.due, _day(t)).abs(), d, t));
          }
        }
      }
    }
    // Payee matches first, then closest dates, so a payment settles the bill
    // it belongs to.
    pairs.sort((a, b) {
      int c = a.$1.compareTo(b.$1);
      if (c == 0) c = a.$2.compareTo(b.$2);
      return c != 0 ? c : a.$3.due.compareTo(b.$3.due);
    });
    final Set<String> used = {};
    for (final (_, _, BillDue d, KerbTxn t) in pairs) {
      if (!d.paid && used.add(t.id)) d.payment = t;
    }

    bool paidNow(BillDue d) => d.paid && period.contains(d.payment!.date);
    dues.removeWhere((d) {
      if (!d.settled) {
        final DateTime? from = d.bill.chasedFrom;
        return from != null && d.due.isBefore(from);
      }
      return d.due.isBefore(period.start) && !paidNow(d);
    });
    dues.sort((a, b) => a.due.compareTo(b.due));
    int cycle = 0;
    for (final BillDue d in dues) {
      if (!d.paid) cycle += d.bill.pence;
      if (paidNow(d)) cycle -= d.payment!.pence;
    }
    return BillPlan._(bills, dateOnly(now), period.end, dues, cycle);
  }

  final List<Bill> bills;
  final DateTime today;
  final DateTime payday;

  /// Every due date from the start of the pay period to payday, plus late ones
  /// from before it that were unpaid when it started, in order.
  final List<BillDue> dues;

  /// What these bills take out of this period's pay, paid or not.
  final int cyclePence;

  /// Still to leave the account before payday.
  late final List<BillDue> unpaid = dues.where((d) => !d.settled).toList();

  late final int unpaidPence = unpaid.fold(0, (n, d) => n + d.bill.pence);

  /// Load transactions from here to see whether late bills were paid.
  static DateTime historyFrom(List<Bill> bills, DateTime periodStart) {
    DateTime from = periodStart;
    for (final Bill b in bills) {
      final DateTime? d = b.chasedFrom;
      if (d != null && d.isBefore(from)) from = d;
    }
    return addDays(from, -10);
  }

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

/// [payee] is a normalised name.
bool _isPayee(Bill b, String payee) {
  if (b.canRecognise) return payee.contains(normaliseMerchant(b.keyword));
  final String name = normaliseMerchant(b.name);
  return name.isNotEmpty && " $payee ".contains(" $name ");
}

bool _nearAmount(Bill b, int pence) => (pence - b.pence).abs() * 10 <= b.pence;

/// Tells which past payments belong to bills he listed, so the same bill isn't
/// also held back because Kerb spotted it itself.
class ListedPayments {
  ListedPayments(this.bills);
  final List<Bill> bills;
  final Set<String> _used = {};

  /// True for a payment to a listed bill's payee that is near its amount or
  /// its due date (rent can go up), or for exactly its amount when it was
  /// due, one payment for each due date. [payee] is a normalised name.
  bool contains(String payee, int pence, DateTime day) {
    if (pence <= 0) return false;
    final DateRange around = DateRange(addDays(day, -10), addDays(day, 11));
    for (final Bill b in bills) {
      if (_isPayee(b, payee) &&
          (_nearAmount(b, pence) ||
              _repeating(b, around).any((d) => _window(d).contains(day)))) {
        return true;
      }
    }
    for (final Bill b in bills) {
      if (pence != b.pence) continue;
      for (final DateTime d in occurrences(b, around)) {
        if (_window(d).contains(day) && _used.add("${b.id} ${isoDate(d)}")) {
          return true;
        }
      }
    }
    return false;
  }
}

/// What to hold back for bills: the larger of what Kerb worked out from past
/// payments and what he listed, so a bill in both is never counted twice.
int billsToHold({required int detected, required int listed}) =>
    detected > listed ? detected : listed;
