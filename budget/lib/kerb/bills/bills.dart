// Kerb: fixed commitments (rent, family payments, bills) and which of them
// still have to leave the account before the next payday.
//
// Pure Dart, in pence, unit-tested directly. He types every name and amount;
// nothing here moves money or talks to Monzo.
//
// A due date is ticked off only by a payment to the bill's payee: one within
// 10% of the amount, a few that add up to it, or an amount that payee has
// taken before (energy varies). Anything less certain, such as the right
// amount to an unknown payee, is offered to him as a question. Until it's
// paid it stays held back, however late, unless he says it's paid.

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
    this.past = const [],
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

  /// What the bill was before he changed its amount, date or payee, oldest
  /// first. Each one's [end] is the last day it applied.
  final List<Bill> past;

  /// The first due date to chase.
  DateTime? get chasedFrom => schedule == BillSchedule.once ? anchor : added;

  Bill copyWith(
          {DateTime? added,
          Set<String>? dismissed,
          String? keyword,
          DateTime? start,
          DateTime? end,
          List<Bill>? past}) =>
      Bill(
          id: id,
          name: name,
          pence: pence,
          schedule: schedule,
          day: day,
          anchor: anchor,
          keyword: keyword ?? this.keyword,
          start: start ?? this.start,
          end: end ?? this.end,
          added: added ?? this.added,
          dismissed: dismissed ?? this.dismissed,
          past: past ?? this.past);

  /// This bill as [edited], with the old terms kept for due dates before
  /// [from], so a rent rise doesn't make last year's rent look unpaid.
  Bill revised(Bill edited, DateTime from) {
    final bool same = pence == edited.pence &&
        schedule == edited.schedule &&
        day == edited.day &&
        anchor == edited.anchor &&
        keyword == edited.keyword;
    final DateTime last = addDays(from, -1);
    final DateTime? known = past.isEmpty ? added : past.last.end;
    final bool nothingBefore = (known != null && !known.isBefore(last)) ||
        (start != null && start!.isAfter(last));
    if (same ||
        nothingBefore ||
        schedule == BillSchedule.once ||
        edited.schedule == BillSchedule.once) {
      return edited.copyWith(past: past);
    }
    final DateTime until = end == null || end!.isAfter(last) ? last : end!;
    return edited.copyWith(
        past: [...past, copyWith(end: until, dismissed: {}, past: [])]);
  }

  /// Every set of terms with the dates it covers, the current one last.
  List<Bill> get versions {
    if (past.isEmpty) return [this];
    final DateTime from = addDays(past.last.end!, 1);
    return [
      for (int i = 0; i < past.length; i++)
        i == 0 ? past[i] : past[i]._from(addDays(past[i - 1].end!, 1)),
      _from(from)
    ];
  }

  Bill _from(DateTime first) =>
      start != null && !start!.isBefore(first) ? this : copyWith(start: first);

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
        if (past.isNotEmpty) "past": [for (final Bill b in past) b.toJson()],
      };

  static Bill? fromJson(dynamic j) {
    if (j is! Map) return null;
    final dynamic id = j["id"], name = j["name"], pence = j["pence"];
    if (id is! String || name is! String || pence is! int) return null;
    DateTime? date(String k) => j[k] is String ? parseIsoDate(j[k]) : null;
    final dynamic day = j["day"], dismissed = j["dismissed"], past = j["past"];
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
      past: past is List
          ? [
              for (final Bill? b in past.map(Bill.fromJson))
                if (b != null && b.end != null) b
            ]
          : const [],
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
  BillDue(this.bill, this.due, this.pence);
  final Bill bill;
  final DateTime due;

  /// The amount on that date; [Bill.pence] is what it is now.
  final int pence;

  /// The payments that settled it.
  List<KerbTxn> payments = const [];
  bool get paid => payments.isNotEmpty;

  /// A payment that may be this one. Only he can say.
  KerbTxn? maybe;

  /// How many of the bill's due dates that payee fits.
  int maybeFits = 0;

  /// He marked it paid himself.
  bool get dismissed => bill.dismissed.contains(isoDate(due));
  bool get settled => paid || dismissed;

  /// The working day it should leave the account.
  late final DateTime leaves = workingDayOnOrAfter(due);

  /// Should have left the account by [today].
  bool lateOn(DateTime today) => !settled && leaves.isBefore(dateOnly(today));
}

/// How much earlier than usual a payment can be for Kerb to ask about it.
const int _askEarlyDays = 14;

class BillPlan {
  BillPlan._(this.bills, this.today, this.period, this.dues);

  /// [txns] should start at [historyFrom] so late bills from earlier pay
  /// periods can be seen as paid.
  factory BillPlan(List<Bill> bills, Iterable<KerbTxn> txns, DateRange period,
      DateTime now) {
    // Moves between his own accounts never pay a bill, and nor does a payment
    // that came back.
    final List<KerbTxn> list = [
      for (final KerbTxn t in txns)
        if (!t.isTransfer) t
    ];
    final List<String> names = [
      for (final KerbTxn t in list) normaliseMerchant(t.name)
    ];
    final Set<int> back = returnedPayments([
      for (int i = 0; i < list.length; i++)
        (payee: names[i], pence: list[i].pence, day: _day(list[i]))
    ]);
    final List<_Paid> out = [
      for (int i = 0; i < list.length; i++)
        if (list[i].pence < 0 && !back.contains(i)) _Paid(list[i], names[i])
    ];

    // Dues over a month old are only chased where his transactions go back
    // far enough to show whether they were paid.
    DateTime known = addDays(period.start, -35);
    for (final KerbTxn t in txns) {
      if (_day(t).isBefore(known)) known = _day(t);
    }

    final List<BillDue> dues = [];
    final List<_Listed> listed = [];
    for (final Bill b in bills) {
      final DateTime chased = b.chasedFrom ?? period.start;
      // A bill due on a holiday just before then may still be on its way.
      final DateTime first = addDays(
          chased.isBefore(period.start) ? chased : period.start, -10);
      final List<BillDue> own = [
        for (final Bill v in b.versions)
          for (final DateTime d in occurrences(v, DateRange(first, period.end)))
            BillDue(b, d, v.pence)
      ];
      own.removeWhere((d) =>
          d.due.isBefore(period.start) &&
          (d.leaves.isBefore(chased) || d.due.isBefore(known)));
      dues.addAll(own);
      listed.add(_Listed(b, own, [
        for (final _Paid t in out)
          if (_isPayee(b, t.payee)) t
      ]));
    }
    for (final _Listed l in listed) {
      for (final _Paid t in l.payments) {
        t.listed = true;
      }
    }
    _settle(listed);
    _ask(listed, out);

    dues.removeWhere((d) {
      if (!d.settled) {
        final DateTime? from = d.bill.chasedFrom;
        return from != null && d.leaves.isBefore(from);
      }
      return d.due.isBefore(period.start) &&
          !d.payments.any((t) => period.contains(t.date));
    });
    _byDate(dues);
    return BillPlan._(bills, dateOnly(now), period, dues);
  }

  final List<Bill> bills;
  final DateTime today;
  final DateRange period;
  DateTime get payday => period.end;

  /// Every due date from the start of the pay period to payday, plus late ones
  /// from before it that were unpaid when it started, in order.
  final List<BillDue> dues;

  int _paidNow(BillDue d) => d.payments
      .where((t) => period.contains(t.date))
      .fold(0, (n, t) => n - t.pence);

  /// What these bills take out of this period's pay, paid or not.
  late final int cyclePence =
      dues.fold(0, (n, d) => n + (d.paid ? _paidNow(d) : d.pence));

  /// The part of it that left the account today.
  late final int paidTodayPence = dues
      .expand((d) => d.payments)
      .where((t) => isSameDay(_day(t), today))
      .fold(0, (n, t) => n - t.pence);

  /// The part of it that last period's pay was already held back for: due on a
  /// weekend or holiday before payday, so leaving on or after it.
  late final int carriedPence = dues
      .where((d) =>
          d.due.isBefore(period.start) && !d.leaves.isBefore(period.start))
      .fold(0, (n, d) => n + (d.paid ? _paidNow(d) : d.pence));

  /// Still to leave the account before payday.
  late final List<BillDue> unpaid = dues.where((d) => !d.settled).toList();

  late final int unpaidPence = unpaid.fold(0, (n, d) => n + d.pence);

  /// The latest one of each bill where Kerb has a payment to ask about. Saying
  /// yes to an unknown payee settles the earlier ones too.
  late final List<BillDue> toCheck = () {
    final Map<String, BillDue> best = {};
    for (final BillDue d in unpaid) {
      if (d.maybe == null) continue;
      final BillDue? b = best[d.bill.id];
      if (b == null || d.maybeFits >= b.maybeFits) best[d.bill.id] = d;
    }
    return best.values.toList();
  }();

  /// Load transactions from here to see whether late bills were paid.
  static DateTime historyFrom(List<Bill> bills, DateTime periodStart) {
    DateTime from = periodStart;
    for (final Bill b in bills) {
      final DateTime? d = b.chasedFrom;
      if (d != null && d.isBefore(from)) from = d;
    }
    return addDays(from, -28);
  }

  /// Null when [availablePence] (account balance less money set aside)
  /// covers every unpaid bill, and [spotted]: the ones Kerb expects itself.
  Shortfall? shortfall(int availablePence, {List<BillDue> spotted = const []}) {
    final List<BillDue> held = _byDate([...unpaid, ...spotted]);
    int left = availablePence;
    BillDue? first;
    for (final BillDue d in held) {
      left -= d.pence;
      if (left < 0) first ??= d;
    }
    return first == null ? null : Shortfall(-left, first);
  }
}

List<BillDue> _byDate(List<BillDue> dues) =>
    dues..sort((a, b) => a.due.compareTo(b.due));

class Shortfall {
  const Shortfall(this.pence, this.first);
  final int pence;

  /// The first bill the money doesn't cover.
  final BillDue first;
}

DateTime _day(KerbTxn t) => dateOnly(t.date.isUtc ? t.date.toLocal() : t.date);

class _Paid {
  _Paid(this.txn, this.payee);
  final KerbTxn txn;

  /// Normalised.
  final String payee;
  late final DateTime day = _day(txn);
  int get pence => -txn.pence;
  bool used = false;

  /// To the payee of a listed bill, so only offered as another bill (a
  /// deposit, say) when the amount is exact.
  bool listed = false;
}

/// One listed bill, its due dates and the payments to its payee.
class _Listed {
  _Listed(this.bill, this.dues, this.payments);
  final Bill bill;
  final List<BillDue> dues;
  final List<_Paid> payments;
}

int _gap(BillDue d, _Paid t) => daysBetween(d.leaves, t.day).abs();

/// Ticks off due dates with payments to the bill's own payee.
void _settle(List<_Listed> listed) {
  // The exact amount first, then the closest date, so a payment settles the
  // due date it belongs to.
  final List<(int, int, BillDue, _Paid)> pairs = [];
  for (final _Listed l in listed) {
    final Set<int> amounts = {for (final Bill v in l.bill.versions) v.pence};
    for (final _Paid t in l.payments) {
      if (!amounts.any((p) => _near(p, t.pence))) continue;
      for (final BillDue d in l.dues) {
        if (t.day.isBefore(_window(d.due).start)) continue;
        pairs.add((t.pence == d.pence ? 0 : 1, _gap(d, t), d, t));
      }
    }
  }
  pairs.sort((a, b) {
    int c = a.$1.compareTo(b.$1);
    if (c == 0) c = a.$2.compareTo(b.$2);
    return c != 0 ? c : a.$3.due.compareTo(b.$3.due);
  });
  for (final (_, _, BillDue d, _Paid t) in pairs) {
    if (d.paid || t.used) continue;
    t.used = true;
    d.payments = [t.txn];
  }

  // Then other amounts to that payee around each due date, taken together.
  for (final _Listed l in listed) {
    final Map<BillDue, List<_Paid>> around = {};
    for (final _Paid t in l.payments) {
      if (t.used) continue;
      BillDue? best;
      for (final BillDue d in l.dues) {
        if (d.paid || !_window(d.due).contains(t.day)) continue;
        if (best == null || _gap(d, t) < _gap(best, t)) best = d;
      }
      if (best != null) (around[best] ??= []).add(t);
    }
    final Map<BillDue, int> sums = around.map((d, ts) =>
        MapEntry(d, ts.fold(0, (int n, _Paid t) => n + t.pence)));
    for (final MapEntry<BillDue, int> e in sums.entries) {
      final int sum = e.value, due = e.key.pence;
      // About as much as another time it wasn't the listed amount: that's
      // how much this bill really is.
      final bool usual = sum * 2 >= due &&
          sum * 2 <= due * 3 &&
          sums.entries.any((o) =>
              o.key != e.key && (o.value - sum).abs() * 4 <= o.value);
      if (!usual && !_near(due, sum)) continue;
      e.key.payments = [for (final _Paid t in around[e.key]!) t.txn];
      for (final _Paid t in around[e.key]!) {
        t.used = true;
      }
    }
  }
}

/// Finds a payment to ask about for each due date still unpaid.
void _ask(List<_Listed> listed, List<_Paid> out) {
  final List<(int, int, BillDue, _Paid)> pairs = [];
  final Map<String, Set<DateTime>> fits = {};
  String who(BillDue d, _Paid t) => "${d.bill.id} ${t.payee}";
  for (final _Listed l in listed) {
    for (final BillDue d in l.dues) {
      if (d.settled) continue;
      final DateRange window = _window(d.due);
      for (final _Paid t in out) {
        if (t.used) continue;
        final int off = (t.pence - d.pence).abs();
        final bool near = _near(d.pence, t.pence);
        final bool around = window.contains(t.day);
        if (l.payments.contains(t)) {
          final bool early =
              near && !t.day.isBefore(addDays(window.start, -_askEarlyDays));
          if (around || early) pairs.add((0, _gap(d, t), d, t));
        } else if (near &&
            (off == 0 || !t.listed) &&
            !t.day.isBefore(window.start) &&
            t.day.isBefore(addDays(window.end, 7))) {
          pairs.add((off == 0 ? 1 : 2, _gap(d, t), d, t));
          (fits[who(d, t)] ??= {}).add(d.due);
        }
      }
    }
  }
  // Its own payee first, then whoever is paid around most of its due dates.
  int fit(BillDue d, _Paid t) => fits[who(d, t)]?.length ?? 1000;
  pairs.sort((a, b) {
    int c = fit(b.$3, b.$4).compareTo(fit(a.$3, a.$4));
    if (c == 0) c = a.$1.compareTo(b.$1);
    return c != 0 ? c : a.$2.compareTo(b.$2);
  });
  for (final (_, _, BillDue d, _Paid t) in pairs) {
    if (d.maybe != null || t.used) continue;
    t.used = true;
    d.maybe = t.txn;
    d.maybeFits = fit(d, t);
  }
}

/// Payments that came back: a payment out, then about the same amount in from
/// the same payee within [_returnDays] days (a bounced direct debit or
/// standing order). Gives the positions of both. [payee] is normalised and
/// money in is positive.
Set<int> returnedPayments(
    List<({String payee, int pence, DateTime day})> list) {
  final Map<String, List<int>> paid = {};
  for (int i = 0; i < list.length; i++) {
    if (list[i].pence < 0 && list[i].payee.isNotEmpty) {
      (paid[list[i].payee] ??= []).add(i);
    }
  }
  final Set<int> out = {};
  for (int i = 0; i < list.length; i++) {
    if (list[i].pence <= 0) continue;
    int? best;
    for (final int p in paid[list[i].payee] ?? const <int>[]) {
      final int days = daysBetween(list[p].day, list[i].day);
      if (out.contains(p) || days < 0 || days > _returnDays) continue;
      if (!_near(-list[p].pence, list[i].pence)) continue;
      if (best == null || list[p].day.isAfter(list[best].day)) best = p;
    }
    if (best != null) out.addAll([best, i]);
  }
  return out;
}

const int _returnDays = 35;

/// Whether this payment is to the bill's payee: the one he typed, or one
/// named after the bill. [payee] is a normalised name.
bool _isPayee(Bill b, String payee) {
  bool typed = false;
  for (final Bill v in b.versions) {
    if (!v.canRecognise) continue;
    typed = true;
    if (payee.contains(normaliseMerchant(v.keyword))) return true;
  }
  if (typed) return false;
  final String name = normaliseMerchant(b.name);
  return name.isNotEmpty && " $payee ".contains(" $name ");
}

bool _near(int bill, int pence) => (pence - bill).abs() * 10 <= bill;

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
          b.versions.any((v) =>
              _near(v.pence, pence) ||
              _repeating(v, around).any((d) => _window(d).contains(day)))) {
        return true;
      }
    }
    for (final Bill b in bills) {
      for (final Bill v in b.versions) {
        if (pence != v.pence) continue;
        for (final DateTime d in occurrences(v, around)) {
          if (_window(d).contains(day) && _used.add("${b.id} ${isoDate(d)}")) {
            return true;
          }
        }
      }
    }
    return false;
  }
}
