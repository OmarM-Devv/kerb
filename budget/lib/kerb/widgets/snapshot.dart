// Kerb: the figures the iPhone widgets show. Pure Dart, whole pence,
// unit-tested directly. The fields are explained in docs/WIDGETS.md.
//
// The widgets can't run any of this, so they get today and the 13 days after
// it, each worked out by the same functions as the app's own screens with
// "now" moved on. That way a new day, week, month or pay period is right even
// if Kerb hasn't been opened.

import 'dart:math' as math;

import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/savings/saved_moves.dart';
import 'package:budget/kerb/savings/savings_math.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/kerb/widgets/could_have.dart';
import 'package:budget/kerb/widgets/quick_categories.dart';

const int widgetDays = 14;
const int _months = 6;

/// How far ahead to look for the next bill.
const int _billDays = 35;

class WidgetInputs {
  const WidgetInputs({
    required this.now,
    required this.started,
    this.payday,
    this.txns = const [],
    this.entries = const [],
    this.bills = const [],
    this.caps = const [],
    this.targets = const Targets(),
    this.choices = const {},
    this.expected = const {},
    this.stopped = const {},
    this.foodTags = const {},
    this.balance,
    this.moves,
    this.fund,
    this.goal,
    this.quick = const [],
    this.cashOut = 0,
  });

  final DateTime now;

  /// When he started with Kerb, which FoodWeek counts from.
  final DateTime started;
  final PaydaySettings? payday;

  /// Must cover [widgetTxnRange].
  final List<KerbTxn> txns;

  /// What FoodMonitor reads.
  final List<Entry> entries;
  final List<Bill> bills;
  final List<CategoryCap> caps;
  final Targets targets;

  /// Review's answers, and the monthly payments Kerb is holding for or was
  /// told have stopped, as the savings plan uses them.
  final Map<String, dynamic> choices;
  final Set<String> expected;
  final Map<String, dynamic> stopped;
  final Set<String> foodTags;
  final LastBalance? balance;
  final SavedMoves? moves;
  final Aim? fund, goal;
  final List<QuickChoice> quick;

  /// Cash he has taken out and not logged yet: already counted as spent.
  final int cashOut;
}

/// Every transaction the 14 days need.
DateRange widgetTxnRange(PaydaySettings? payday, List<CategoryCap> caps,
    List<Bill> bills, DateTime now) {
  final DateTime last = addDays(now, widgetDays - 1);
  DateRange range = coveringRange(caps, now, payday: payday)
      .union(coveringRange(caps, last, payday: payday));
  if (payday != null && payday.isConfigured) {
    range = range.union(DateRange(
        BillPlan.historyFrom(bills, budgetFetchRange(payday, now).start),
        range.end));
  }
  return range;
}

/// What the widgets are sent. Top level, so it can run in its own isolate.
Map<String, dynamic> buildWidgetSnapshot(WidgetInputs i) {
  final _Food food = _Food(i);
  final _Money money = _Money(i);
  return {
    'v': 1,
    'generatedAt': i.now.toUtc().toIso8601String(),
    'days': [
      for (int n = 0; n < widgetDays; n++)
        () {
          final DateTime now = n == 0
              ? i.now
              // Midday: the same calendar day whatever the clocks do.
              : DateTime(i.now.year, i.now.month, i.now.day + n, 12);
          return {
            'day': isoDate(now),
            ...money.on(now),
            ...food.on(now),
          };
        }()
    ],
    'swap': food.swap(),
    'quick': {
      'cashOut': i.cashOut,
      'categories': [
        for (final QuickChoice c in pickQuick(i.quick))
          quickJson(c, FoodRules(i.foodTags), i.now)
      ],
    },
  };
}

int _pence(double pounds) => (pounds * 100).round();

/// Safe to spend and bills, worked out as SavingsMonitor and the home card do.
class _Money {
  _Money(this.i) : _expected = i.expected;
  final WidgetInputs i;
  late final FoodRules _rules =
      FoodRules(i.foodTags).learnFrom(i.entries);
  Set<String> _expected;
  BillPlan? _today;
  Set<String> _regular = {};

  Map<String, dynamic> on(DateTime now) {
    final PaydaySettings? s = i.payday;
    if (s == null || !s.isConfigured) {
      return {'safe': null, 'nextBill': _nextBill(i.bills, null, now)};
    }
    final DateRange fetch = budgetFetchRange(s, now);
    List<KerbTxn> within(DateRange r) =>
        i.txns.where((t) => r.contains(t.date)).toList();
    final DateRange period = budgetPayPeriod(s, within(fetch), now);
    final bool later = _today != null && period.start != _today!.period.start;
    final List<Bill> bills =
        later ? _paidOnTime(i.bills, period.start) : i.bills;
    final BillPlan plan = BillPlan(
        bills,
        within(DateRange(BillPlan.historyFrom(bills, fetch.start), fetch.end)),
        period,
        now);
    final Forecast forecast = Forecast(s, i.caps, i.targets.food,
        later ? [...i.entries, ..._monthlyBefore(period.start)] : i.entries,
        _rules, now, i.choices,
        payPeriod: period,
        listed: plan,
        stillExpected: _expected,
        stopped: i.stopped);
    _expected = forecast.expected;
    if (_today == null) {
      _today = plan;
      _regular = forecast.expected;
    }

    // As LastBalance.load decides it, on each day.
    final LastBalance? b = i.balance == null ||
            now.toUtc().difference(i.balance!.at) > LastBalance.maxAge &&
                i.balance!.at.isBefore(
                    addDays(period.start, LastBalance.payLandsDays))
        ? null
        : i.balance;
    final int planned = forecast.current.savings;
    final SafeToSpend safe = computeSafeToSpend(
        s, within(coveringRange(i.caps, now, payday: s)), now,
        heldPence: forecast.extraHeld,
        billsToday: forecast.paidToday,
        carried: forecast.carried,
        // The next pay isn't in the balance Kerb last saw.
        balance: b == null || later
            ? null
            : LastBalance(
                pence: b.pence,
                at: b.at,
                savedAlready: math.min(
                    i.moves?.between(period.start, b.at) ?? 0, planned),
                carried: forecast.carried));
    final double left = math.min(safe.remaining, safe.balance ?? safe.remaining);
    return {
      'safe': {
        'today': _pence(safe.safeToSpendToday),
        // Below zero says how far over, so the widget can too.
        'left': safe.isOverspent
            ? _pence(safe.remaining)
            : math.max(0, _pence(left)),
        // When the bank balance is the lower of the two.
        if (!safe.isOverspent && left < safe.remaining)
          'budget': _pence(safe.remaining),
        'daysToPayday': safe.daysLeft,
        'over': safe.isOverspent,
      },
      'nextBill': _nextBill(bills, plan, now),
    };
  }

  /// Bills due between now and [payday] will most likely have been paid by
  /// then. Without this the new pay would be held back for them a second time.
  List<Bill> _paidOnTime(List<Bill> bills, DateTime payday) => [
        for (final Bill b in bills)
          b.copyWith(dismissed: {
            ...b.dismissed,
            for (final BillDue d in _today!.unpaid)
              if (d.bill.id == b.id &&
                  !d.leaves.isBefore(_today!.today) &&
                  d.leaves.isBefore(payday))
                isoDate(d.due)
          })
      ];

  /// The same for the monthly payments Kerb found by itself.
  List<Entry> _monthlyBefore(DateTime payday) {
    final Map<String, Entry> last = {};
    for (final Entry e in i.entries) {
      if (!_regular.contains(e.key) || e.spent == 0) continue;
      final Entry? seen = last[e.key];
      if (seen == null || e.when.isAfter(seen.when)) last[e.key] = e;
    }
    return [
      for (final Entry e in last.values)
        if (_monthAfter(e.when) case final DateTime next
            when !next.isBefore(dateOnly(i.now)) && next.isBefore(payday))
          Entry(next, e.name, e.category, e.pence,
              source: e.source, categoryId: e.categoryId)
    ];
  }

  static DateTime _monthAfter(DateTime d) => DateTime(d.year, d.month + 1,
      math.min(d.day, daysInMonth(d.year, d.month + 1)));

  /// The next one still to leave the account, even if that's after payday.
  Map<String, dynamic>? _nextBill(
      List<Bill> bills, BillPlan? plan, DateTime now) {
    final DateTime today = dateOnly(now);
    final DateRange ahead =
        DateRange(plan?.payday ?? today, addDays(today, _billDays));
    final List<BillDue> next = [
      ...?plan?.unpaid,
      for (final Bill b in bills)
        for (final Bill v in b.versions)
          for (final DateTime d in occurrences(v, ahead)) BillDue(b, d, v.pence)
    ]
        .where((d) => !d.settled && !d.leaves.isBefore(today))
        .toList()
      ..sort((a, b) => a.due.compareTo(b.due));
    if (next.isEmpty) return null;
    return {
      'name': next.first.bill.name,
      'amount': next.first.pence,
      'day': isoDate(next.first.due),
    };
  }
}

/// Eating out, always counted by FoodWeek so the widgets can't disagree with the
/// app about what it is.
class _Food {
  _Food(this.i);
  final WidgetInputs i;
  late final FoodRules rules = FoodRules(i.foodTags);
  final Map<String, int> _soFar = {};

  late final DateTime? first = i.entries.isEmpty
      ? null
      : dateOnly(i.entries
          .map((e) => e.when)
          .reduce((a, b) => a.isBefore(b) ? a : b));

  FoodWeek _at(DateTime now) => FoodWeek(
      i.entries, rules, now, i.started, i.targets.day, i.targets.food);

  /// Nothing is dated after today, so these only change with the week or the
  /// month.
  FoodWeek _week(DateTime now) => _weeks[
      '${prepWeek(now, i.targets.day).key} ${now.month}'] ??= _at(now);
  final Map<String, FoodWeek> _weeks = {};

  /// Eating out from the 1st of [day]'s month to the end of [day].
  int _monthTo(DateTime day) => _soFar[isoDate(day)] ??= _at(
          addDays(day, 1).subtract(const Duration(milliseconds: 1)))
      .monthSpent;
  int _month(DateTime m) => _monthTo(DateTime(m.year, m.month + 1, 0));

  /// Kerb has this month from its first day, so it can be compared.
  bool _whole(DateTime m) =>
      first != null &&
      !first!.isAfter(m) &&
      i.entries.any((e) => e.when.year == m.year && e.when.month == m.month);

  Map<String, dynamic> on(DateTime now) {
    final FoodWeek week = _week(now);
    final DateTime month = DateTime(now.year, now.month);
    final DateTime last = DateTime(now.year, now.month - 1);
    final List<DateTime> before = [
      for (int n = _months - 1; n > 0; n--)
        if (_whole(DateTime(now.year, now.month - n)))
          DateTime(now.year, now.month - n)
    ];
    return {
      'week': {
        'spent': week.spent,
        'cap': week.limit,
        'start': isoDate(week.week.start),
        'streak': week.streak,
      },
      'month': {
        'spent': week.monthSpent,
        'label': _label(month),
        'soFarLastMonth': _whole(last)
            ? _monthTo(DateTime(last.year, last.month,
                math.min(now.day, daysInMonth(last.year, last.month))))
            : null,
        'average': before.isEmpty
            ? null
            : (before.map(_month).reduce((a, b) => a + b) / before.length)
                .round(),
      },
      'months': [
        for (final DateTime m in before)
          {'label': _label(m), 'total': _month(m)},
        {'label': _label(month), 'total': week.monthSpent},
      ],
    };
  }

  static String _label(DateTime m) =>
      formatShortDate(m).split(' ').last;

  /// The last two months: from this date two months ago until now, or from
  /// where his history starts.
  Map<String, dynamic>? swap() {
    final DateTime now = i.now;
    if (first == null) return null;
    DateTime from = DateTime(now.year, now.month - 2);
    from = DateTime(from.year, from.month,
        math.min(now.day, daysInMonth(from.year, from.month)));
    if (first!.isAfter(from)) from = first!;
    int spent = _week(now).monthSpent;
    for (DateTime m = DateTime(from.year, from.month);
        m.isBefore(DateTime(now.year, now.month));
        m = DateTime(m.year, m.month + 1)) {
      spent += _month(m);
    }
    if (from.day > 1) spent -= _monthTo(addDays(from, -1));
    if (spent <= 0) return null;
    final int weekly = i.targets.food;
    final int kept = spent -
        weeklyAllowance(weekly, DateRange(from, addDays(dateOnly(now), 1)));
    return {
      'spent': spent,
      'label': 'since ${from.day} ${_label(from)}',
      'couldHaveKept': kept > 0 ? kept : null,
      'limitLabel': 'at ${formatGbpCompact(weekly / 100)} a week',
      'ideas': [
        for (final Idea idea in swapIdeas(spent, fund: i.fund, goal: i.goal))
          idea.toJson()
      ],
    };
  }
}
