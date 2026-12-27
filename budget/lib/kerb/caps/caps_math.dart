// Kerb: per-category spending caps and their 80% / 100% alerts.
// Pure Dart, unit-tested directly.
//
// Kerb's caps are deliberately simpler than Cashew's budgets: one limit per
// expense category, per week (Monday start), calendar month, or pay period.

import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/payday_math.dart';

enum CapPeriod {
  /// Monday to Sunday.
  weekly,

  /// 1st to the end of the calendar month.
  monthly,

  /// Payday to payday (falls back to the calendar month if payday isn't set).
  payPeriod,
}

String capPeriodLabel(CapPeriod p) => switch (p) {
      CapPeriod.weekly => "Weekly",
      CapPeriod.monthly => "Monthly",
      CapPeriod.payPeriod => "Pay period",
    };

String capPeriodNoun(CapPeriod p) => switch (p) {
      CapPeriod.weekly => "this week",
      CapPeriod.monthly => "this month",
      CapPeriod.payPeriod => "this pay period",
    };

class CategoryCap {
  const CategoryCap({
    required this.categoryPk,
    required this.limit,
    this.period = CapPeriod.monthly,
  });

  final String categoryPk;

  /// Positive pounds.
  final double limit;
  final CapPeriod period;

  Map<String, dynamic> toJson() =>
      {"categoryPk": categoryPk, "limit": limit, "period": period.name};

  static CategoryCap? fromJson(dynamic json) {
    if (json is! Map) return null;
    final dynamic pk = json["categoryPk"];
    final dynamic limit = json["limit"];
    if (pk is! String || limit is! num || limit <= 0) return null;
    return CategoryCap(
      categoryPk: pk,
      limit: limit.toDouble(),
      period: CapPeriod.values.firstWhere((p) => p.name == json["period"],
          orElse: () => CapPeriod.monthly),
    );
  }
}

/// Monday-start week containing [d].
DateRange weekContaining(DateTime d) {
  final DateTime start = addDays(dateOnly(d), -(d.weekday - DateTime.monday));
  return DateRange(start, addDays(start, 7));
}

/// Calendar month containing [d].
DateRange monthContaining(DateTime d) =>
    DateRange(DateTime(d.year, d.month, 1), DateTime(d.year, d.month + 1, 1));

/// [txns] shows whether pay landed early, as in safe to spend.
DateRange capRange(CapPeriod period, DateTime now,
    {PaydaySettings? payday, Iterable<KerbTxn> txns = const []}) {
  switch (period) {
    case CapPeriod.weekly:
      return weekContaining(now);
    case CapPeriod.monthly:
      return monthContaining(now);
    case CapPeriod.payPeriod:
      return payday != null && payday.isValid
          ? budgetPayPeriod(payday, txns, now)
          : monthContaining(now);
  }
}

/// Net spending in [categoryPk] inside [range]: expenses add, refunds
/// (positive amounts) subtract. Transfers are ignored. Never below zero.
double capSpent(String categoryPk, Iterable<KerbTxn> txns, DateRange range) {
  double net = 0;
  for (final KerbTxn t in txns) {
    if (t.isTransfer || t.categoryPk != categoryPk) continue;
    if (!range.contains(t.date)) continue;
    net -= t.amount;
  }
  final double rounded = (net * 100).round() / 100;
  return rounded < 0 ? 0 : rounded;
}

enum CapState { ok, warning, over }

const double capWarningFraction = 0.8;

CapState capStateFor(double spent, double limit) {
  if (limit <= 0) return CapState.ok;
  final int spentP = (spent * 100).round();
  final int limitP = (limit * 100).round();
  if (spentP >= limitP) return CapState.over;
  // spent >= 80% of limit, in whole pence (avoids 0.8 float error).
  if (spentP * 10 >= limitP * 8) return CapState.warning;
  return CapState.ok;
}

class CapStatus {
  const CapStatus({required this.cap, required this.range, required this.spent});

  final CategoryCap cap;
  final DateRange range;
  final double spent;

  CapState get state => cap.limit==0 && spent>0 ? CapState.over : capStateFor(spent, cap.limit);
  double get fraction => cap.limit <= 0 ? 0 : spent / cap.limit;
  double get remaining => cap.limit - spent;
  double get overBy => spent > cap.limit ? spent - cap.limit : 0;

  /// Identifies this cap's current period, including the limit so that
  /// changing the limit re-arms its alerts.
  String get periodKey =>
      "${cap.period.name}:${range.key}:${(cap.limit * 100).round()}";
}

List<CapStatus> computeCapStatuses(
  Iterable<CategoryCap> caps,
  Iterable<KerbTxn> txns,
  DateTime now, {
  PaydaySettings? payday,
}) {
  final List<KerbTxn> list = txns.toList();
  return [
    for (final CategoryCap cap in caps)
      () {
        final DateRange range = 
            capRange(cap.period, now, payday: payday, txns: list);
        return CapStatus(
            cap: cap, range: range, spent: capSpent(cap.categoryPk, list, range));
      }(),
  ];
}

/// The range that covers every cap period (and the pay period, if given), so
/// one query fetches everything the caps and home card need.
DateRange coveringRange(Iterable<CategoryCap> caps, DateTime now,
    {PaydaySettings? payday}) {
  DateRange range = monthContaining(now).union(weekContaining(now));
  if (payday != null && payday.isValid) {
    range = range.union(budgetFetchRange(payday, now));
  }
  return range;
}

class CapAlert {
  const CapAlert({required this.status, required this.threshold});

  final CapStatus status;

  /// 80 or 100.
  final int threshold;

  String get categoryPk => status.cap.categoryPk;
}

/// What alerts have already been sent, per category, for its current period.
class CapAlertLedger {
  CapAlertLedger([Map<String, LedgerEntry>? entries]) : entries = entries ?? {};

  final Map<String, LedgerEntry> entries;

  Map<String, dynamic> toJson() =>
      {for (final e in entries.entries) e.key: e.value.toJson()};

  static CapAlertLedger fromJson(Map<String, dynamic>? json) {
    final CapAlertLedger ledger = CapAlertLedger();
    json?.forEach((key, value) {
      if (value is Map) {
        ledger.entries[key] = LedgerEntry(
          periodKey: value["period"] as String? ?? "",
          sent: {
            for (final dynamic t in (value["sent"] as List? ?? const []))
              if (t is int) t
          },
        );
      }
    });
    return ledger;
  }
}

class LedgerEntry {
  LedgerEntry({required this.periodKey, Set<int>? sent}) : sent = sent ?? {};
  final String periodKey;
  final Set<int> sent;

  Map<String, dynamic> toJson() =>
      {"period": periodKey, "sent": sent.toList()..sort()};
}

/// Works out which alerts to send now and records them in [ledger]
/// (mutated in place). Each threshold fires at most once per category per
/// period; a new period starts with a clean slate. Jumping straight past
/// 100% sends only the 100% alert.
List<CapAlert> evaluateCapAlerts(
    Iterable<CapStatus> statuses, CapAlertLedger ledger) {
  final List<CapAlert> out = [];
  for (final CapStatus s in statuses) {
    LedgerEntry? entry = ledger.entries[s.cap.categoryPk];
    if (entry == null || entry.periodKey != s.periodKey) {
      entry = LedgerEntry(periodKey: s.periodKey);
      ledger.entries[s.cap.categoryPk] = entry;
    }
    final CapState state = s.state;
    if (state == CapState.over && !entry.sent.contains(100)) {
      out.add(CapAlert(status: s, threshold: 100));
      entry.sent.addAll({80, 100});
    } else if (state == CapState.warning && !entry.sent.contains(80)) {
      out.add(CapAlert(status: s, threshold: 80));
      entry.sent.add(80);
    }
  }
  return out;
}

/// Notification text for an alert.
({String title, String body}) capAlertText(CapAlert alert, String categoryName,
    String Function(double) money) {
  final CapStatus s = alert.status;
  final String noun = capPeriodNoun(s.cap.period);
  final String resets = formatShortDate(s.range.end);
  if (alert.threshold >= 100) {
    return (
      title: "$categoryName cap reached",
      body: s.overBy > 0
          ? "Over by ${money(s.overBy)} $noun (${money(s.spent)} of "
              "${money(s.cap.limit)}). Resets $resets."
          : "${money(s.spent)} of ${money(s.cap.limit)} spent $noun. "
              "Resets $resets.",
    );
  }
  return (
    title: "$categoryName: ${(s.fraction * 100).floor()}% of cap used",
    body: "${money(s.spent)} of ${money(s.cap.limit)} $noun, "
        "${money(s.remaining)} left until $resets.",
  );
}
