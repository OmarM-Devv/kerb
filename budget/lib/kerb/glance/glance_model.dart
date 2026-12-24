// Kerb: what the "needs and wants" card shows. Pure Dart, whole pence.

import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/review/review.dart';

/// A merchant whose [total] (and so [average]) is what was spent there less
/// refunds, never below zero. [visits] holds the purchases only.
class GlanceMerchant extends Merchant {
  GlanceMerchant(super.key, super.name, this.netPence);
  final int netPence;

  @override
  int get total => netPence;
}

class GlanceData {
  const GlanceData({
    required this.period,
    required this.hasData,
    required this.wantTodayPence,
    required this.needPence,
    required this.wantPence,
    required this.unsortedPence,
    required this.wantAtSamePointLastPeriodPence,
    required this.topWants,
    required this.askAbout,
  });

  final DateRange period;

  /// At least one purchase so far this period, even if since refunded.
  final bool hasData;

  final int wantTodayPence;

  /// So far this period, less refunds. Waste counts inside [wantPence].
  final int needPence, wantPence, unsortedPence;

  /// Wants over the same number of days into the last period. Null when the
  /// ledger has nothing at all for those days; 0 means it does, but no wants.
  final int? wantAtSamePointLastPeriodPence;

  /// Every merchant with wants this period, largest first.
  final List<Merchant> topWants;

  /// The one largest unsorted merchant that an answer can be saved for.
  final Merchant? askAbout;

  int get spentPence => needPence + wantPence + unsortedPence;
}
