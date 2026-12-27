// Kerb: "Safe to spend today", with its data sources injected so it is
// widget-tested inside a plain MaterialApp. KerbHomeSummary wires it to the
// database.
//
// Live updates: one drift stream of transactions covering the pay period and
// every cap period; settings changes arrive via kerbBudgetSettingsChanged;
// a timer re-evaluates at midnight.

import 'dart:async';

import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/home_summary_math.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/savings/reserve.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';

class KerbHomeSummaryView extends StatefulWidget {
  const KerbHomeSummaryView({
    super.key,
    this.store,
    required this.txns,
    required this.categories,
    this.onOpenPayday,
    this.onOpenCaps,
    this.clock,
    this.heldPence=0,
    this.heldFor,
    this.offerSetup = true,
  });

  final int heldPence;

  /// The pay period [heldPence] was worked out for.
  final DateRange? heldFor;

  /// Ask for a payday here when there isn't one.
  final bool offerSetup;
  final KerbStore? store;
  final KerbTxnSource txns;
  final KerbCategorySource categories;
  final VoidCallback? onOpenPayday;
  final VoidCallback? onOpenCaps;
  final DateTime Function()? clock;

  @override
  State<KerbHomeSummaryView> createState() => _KerbHomeSummaryViewState();
}

class _KerbHomeSummaryViewState extends State<KerbHomeSummaryView> {
  bool _loaded = false;
  PaydaySettings? _payday;
  List<CategoryCap> _caps = const [];

  /// Null until first read. Without them the figure would be too high.
  List<KerbTxn>? _txns;
  Map<String, String> _names = const {};
  LastBalance? _balance;
  int _billsToday = 0, _carried = 0;
  DateTime? _notesDay;

  DateRange? _range;
  DateTime? _rangeDay;
  StreamSubscription<List<KerbTxn>>? _txnSub;
  StreamSubscription<List<CategoryInfo>>? _catSub;
  Timer? _midnight;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    kerbBudgetSettingsChanged.addListener(_reload);
    _catSub = widget.categories.watchExpenseCategories().listen((cats) {
      if (!mounted) return;
      setState(() => _names = {for (final c in cats) c.pk: c.name});
    });
    _reload();
  }

  @override
  void dispose() {
    kerbBudgetSettingsChanged.removeListener(_reload);
    _txnSub?.cancel();
    _catSub?.cancel();
    _midnight?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    final PaydaySettings? payday = await PaydayStore(widget.store).load();
    final List<CategoryCap> caps = await CapsStore(widget.store).loadCaps();
    final LastBalance? balance =
        await LastBalance.load(widget.store ?? KerbStore.instance, _now());
    final DateTime day = _now();
    final notes = await readBalanceNotes(
        widget.store ?? KerbStore.instance, day, day);
    if (!mounted) return;
    setState(() {
      _balance = balance;
      _billsToday = notes.billsToday;
      _carried = notes.carried;
      _notesDay = day;
      _payday = payday;
      _caps = caps;
      _loaded = true;
    });
    _subscribe(force: true);
  }

  void _subscribe({bool force = false}) {
    final DateTime now = _now();
    final DateRange range = coveringRange(_caps, now, payday: _payday);
    _rangeDay = dateOnly(now);
    _scheduleMidnight(now);
    if (!force && range == _range) return;
    _range = range;
    _txnSub?.cancel();
    _txnSub = widget.txns.watchRange(range).listen((list) {
      if (!mounted) return;
      setState(() => _txns = list);
    });
  }

  void _scheduleMidnight(DateTime now) {
    _midnight?.cancel();
    // Absolute time until the next local midnight (correct across BST).
    final Duration untilMidnight =
        addDays(now, 1).difference(now) + const Duration(seconds: 1);
    _midnight = Timer(untilMidnight, () {
      if (!mounted) return;
      setState(() {});
      _reload();
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<KerbTxn>? txns = _txns;
    if (!_loaded || txns == null) return const SafeToSpendWaiting();
    final DateTime now = _now();
    if (_rangeDay != null && !isSameDay(_rangeDay!, now)) {
      // The day changed while suspended: move the query on.
      scheduleMicrotask(() {
        if (mounted) _reload();
      });
    }
    final HomeSummaryData data = computeHomeSummary(
      payday: _payday,
      heldPence:widget.heldPence,
      balance: _balance,
      // Yesterday's rent doesn't make room for today's spending.
      billsToday:
          _notesDay != null && isSameDay(_notesDay!, now) ? _billsToday : 0,
      carried: _carried,
      caps: _caps,
      txns: txns,
      categoryNames: _names,
      now: now,
    );
    // The held amount is still the last period's until savings catches up.
    final DateRange? period = data.budget?.period, heldFor = widget.heldFor;
    if (period != null && heldFor != null && heldFor != period) {
      return const SafeToSpendWaiting();
    }
    return KerbHomeSummaryCard(
      data: data,
      offerSetup: widget.offerSetup,
      onOpenPayday: widget.onOpenPayday,
      onOpenCaps: widget.onOpenCaps,
    );
  }
}

/// The card's shape while there's no figure yet: never a wrong one.
class SafeToSpendWaiting extends StatelessWidget {
  const SafeToSpendWaiting({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
      label: 'Loading',
      child: const KerbCard(child: SizedBox(height: 37)));
}

/// Stateless rendering of [HomeSummaryData].
class KerbHomeSummaryCard extends StatelessWidget {
  const KerbHomeSummaryCard({
    super.key,
    required this.data,
    this.offerSetup = true,
    this.onOpenPayday,
    this.onOpenCaps,
  });

  final bool offerSetup;
  final HomeSummaryData data;
  final VoidCallback? onOpenPayday;
  final VoidCallback? onOpenCaps;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    final SafeToSpend? budget = data.budget;
    final bool top = budget != null || offerSetup;
    if (!top && !data.hasCapAlerts) return const SizedBox.shrink();
    return KerbCard(
      color: budget?.isOverspent ?? false ? c.alertTint : null,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (top) MergeSemantics(
            child: Semantics(
              button: true,
              child: InkWell(
                key: const ValueKey("kerbBudgetPanel"),
                onTap: onOpenPayday,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: budget == null
                      ? const _SetUpPrompt()
                      : _BudgetBody(budget: budget),
                ),
              ),
            ),
          ),
          if (data.hasCapAlerts)
            InkWell(
              key: const ValueKey("kerbCapsPanel"),
              onTap: onOpenCaps,
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, top ? 0 : 4, 16, 8),
                child: _CapAlerts(data: data, line: top),
              ),
            ),
        ],
      ),
    );
  }
}

class _SetUpPrompt extends StatelessWidget {
  const _SetUpPrompt();

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    return Row(children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const KerbText("Set up your payday budget", 15, 20, bold: true),
            KerbText("See what’s safe to spend each day", 13, 17,
                color: c.ink2),
          ],
        ),
      ),
      const SizedBox(width: 12),
      const KerbChevron(),
    ]);
  }
}

class _BudgetBody extends StatelessWidget {
  const _BudgetBody({required this.budget});
  final SafeToSpend budget;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    final bool large = kerbLargeText(context);
    final bool overToday = budget.leftForToday < 0;
    final double? tomorrow = budget.safeToSpendOn(addDays(budget.today, 1));
    final Color quiet = budget.isOverspent ? c.ink : c.ink2;
    final Widget words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const KerbText("Safe to spend today", 15, 20, bold: true),
        KerbText(daysUntilPaydayText(budget), 13, 17, color: quiet),
      ],
    );
    final Widget figure = KerbAmount(
      (budget.safeToSpendToday * 100).round(),
      28,
      32,
      key: const ValueKey("kerbSafeToSpend"),
      small: 0.62,
      maxScale: 1.6,
      alignment: large
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (large) ...[
          words,
          const SizedBox(height: 4),
          figure,
        ] else
          Row(children: [
            Expanded(child: words),
            const SizedBox(width: 12),
            ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 170),
                child: figure),
          ]),
        if (budget.limitedByBalance && !budget.isOverspent) ...[
          const SizedBox(height: 8),
          KerbText(
              "Limited by your Monzo balance "
              "(${formatGbp(budget.balance! < 0 ? 0 : budget.balance!)} "
              "after money set aside)",
              13,
              17,
              key: const ValueKey("kerbLimitedByBalance"),
              color: quiet),
        ],
        if (budget.isOverspent) ...[
          const SizedBox(height: 8),
          KerbText("Over budget by ${formatGbp(budget.overBy)} this pay period",
              15, 20,
              bold: true, color: c.alertInk),
        ] else if (budget.spentToday > 0) ...[
          const SizedBox(height: 8),
          KerbText(
              "Spent ${formatGbp(budget.spentToday)} of today's "
              "${formatGbp(budget.dailyAllowanceAtStartOfToday)}"
              "${overToday && tomorrow != null ? ". From tomorrow: ${formatGbp(tomorrow)} a day" : ""}",
              13,
              17,
              bold: overToday,
              color: overToday ? c.alertInk : quiet),
        ],
      ],
    );
  }
}

class _CapAlerts extends StatelessWidget {
  const _CapAlerts({required this.data, required this.line});
  final HomeSummaryData data;
  final bool line;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    Widget row(NamedCapStatus cap, IconData icon, Color color, String state) {
      final bool large = kerbLargeText(context);
      final Widget name =
          KerbText(cap.name, 15, 20, color: color, maxLines: large ? 2 : 1);
      final Widget words = KerbText(state, 15, 20, bold: true, color: color);
      return MergeSemantics(
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
                child: large
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [name, words])
                    : name),
            if (!large) ...[const SizedBox(width: 12), words],
          ]),
        ),
      );
    }

    return Column(children: [
      if (line) const KerbLine(),
      const SizedBox(height: 4),
      for (final NamedCapStatus s in data.overCaps)
        row(
            s,
            Icons.block_rounded,
            c.alertInk,
            s.status.overBy > 0
                ? "Over by ${formatGbp(s.status.overBy)}"
                : "Cap reached"),
      for (final NamedCapStatus s in data.warningCaps)
        row(
            s,
            Icons.warning_amber_rounded,
            c.wantInk,
            "${(s.status.fraction * 100).floor()}% · "
            "${formatGbp(s.status.remaining)} left"),
    ]);
  }
}
