// Kerb: what the home card shows, computed from settings, caps and
// transactions. Pure Dart, unit-tested directly.

import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';

class NamedCapStatus {
  const NamedCapStatus(this.status, this.name);
  final CapStatus status;
  final String name;
}

class HomeSummaryData {
  const HomeSummaryData({
    required this.budget,
    required this.overCaps,
    required this.warningCaps,
  });

  /// Null when payday isn't set up.
  final SafeToSpend? budget;

  /// Caps at or over 100%, worst first.
  final List<NamedCapStatus> overCaps;

  /// Caps at 80% to 99%, closest to the limit first.
  final List<NamedCapStatus> warningCaps;

  bool get hasCapAlerts => overCaps.isNotEmpty || warningCaps.isNotEmpty;
}

/// [categoryNames] maps category pk to name; caps whose category no longer
/// exists are left out.
HomeSummaryData computeHomeSummary({
  required PaydaySettings? payday,
  required List<CategoryCap> caps,
  required List<KerbTxn> txns,
  required Map<String, String> categoryNames,
  required DateTime now,
  int heldPence=0,
  LastBalance? balance,
  int? billsToday,
  int? carried,
}) {
  final PaydaySettings? configured =
      payday != null && payday.isConfigured ? payday : null;
  final SafeToSpend? budget =
      configured == null ? null : computeSafeToSpend(configured, txns, now,
          heldPence: heldPence, balance: balance, billsToday: billsToday, carried: carried);
  final List<NamedCapStatus> over = [];
  final List<NamedCapStatus> warning = [];
  for (final CapStatus s
      in computeCapStatuses(caps, txns, now, payday: payday)) {
    final String? name = categoryNames[s.cap.categoryPk];
    if (name == null) continue;
    switch (s.state) {
      case CapState.over:
        over.add(NamedCapStatus(s, name));
      case CapState.warning:
        warning.add(NamedCapStatus(s, name));
      case CapState.ok:
        break;
    }
  }
  over.sort((a, b) => b.status.overBy.compareTo(a.status.overBy));
  warning.sort((a, b) => b.status.fraction.compareTo(a.status.fraction));
  return HomeSummaryData(budget: budget, overCaps: over, warningCaps: warning);
}

/// "12 days until payday (Fri 28 Nov)", "1 day until payday (...)".
String daysUntilPaydayText(SafeToSpend s) {
  final String days = s.daysLeft == 1 ? "1 day" : "${s.daysLeft} days";
  return "$days until payday (${formatShortDate(s.nextPayday)})";
}
