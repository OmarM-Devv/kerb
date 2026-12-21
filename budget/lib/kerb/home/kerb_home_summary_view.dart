// Kerb: the home card's body, with its data sources injected so it is
// widget-tested inside a plain MaterialApp. KerbHomeSummary (the widget on
// Cashew's home page) wires it to the database.
//
// Live updates: one drift stream of transactions covering the pay period and
// every cap period; settings changes arrive via kerbBudgetSettingsChanged;
// a timer re-evaluates at midnight.

import 'dart:async';

import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/home/home_summary_math.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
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
  });

  final int heldPence;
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
  List<KerbTxn> _txns = const [];
  Map<String, String> _names = const {};
  LastBalance? _balance;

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
    if (!mounted) return;
    setState(() {
      _balance = balance;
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
      _subscribe();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    final DateTime now = _now();
    if (_rangeDay != null && !isSameDay(_rangeDay!, now)) {
      // The day changed while suspended: move the query on.
      scheduleMicrotask(() {
        if (mounted) _subscribe();
      });
    }
    final HomeSummaryData data = computeHomeSummary(
      payday: _payday,
      heldPence:widget.heldPence,
      balance: _balance,
      caps: _caps,
      txns: _txns,
      categoryNames: _names,
      now: now,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
      child: KerbHomeSummaryCard(
        data: data,
        onOpenPayday: widget.onOpenPayday,
        onOpenCaps: widget.onOpenCaps,
      ),
    );
  }
}

/// Stateless rendering of [HomeSummaryData].
class KerbHomeSummaryCard extends StatelessWidget {
  const KerbHomeSummaryCard({
    super.key,
    required this.data,
    this.onOpenPayday,
    this.onOpenCaps,
  });

  final HomeSummaryData data;
  final VoidCallback? onOpenPayday;
  final VoidCallback? onOpenCaps;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final SafeToSpend? budget = data.budget;
    final bool alarming = (budget?.isOverspent ?? false) ||
        data.overCaps.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (budget == null)
          _SetUpPrompt(onTap: onOpenPayday)
        else
          _Panel(
            key: const ValueKey("kerbBudgetPanel"),
            color: alarming
                ? scheme.errorContainer
                : scheme.secondaryContainer,
            onTap: onOpenPayday,
            child: _BudgetBody(budget: budget, alarming: alarming),
          ),
        if (data.hasCapAlerts) ...[
          const SizedBox(height: 8),
          _Panel(
            key: const ValueKey("kerbCapsPanel"),
            color: scheme.surfaceContainerHigh,
            onTap: onOpenCaps,
            child: _CapAlerts(data: data),
          ),
        ],
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({super.key, required this.color, required this.child, this.onTap});
  final Color color;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    );
  }
}

class _SetUpPrompt extends StatelessWidget {
  const _SetUpPrompt({this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.event_available_rounded,
                  color: scheme.onSecondaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  "Set up your payday budget",
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.bold),
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  color: scheme.onSecondaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}

class _BudgetBody extends StatelessWidget {
  const _BudgetBody({required this.budget, required this.alarming});
  final SafeToSpend budget;
  final bool alarming;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Color fg =
        alarming ? scheme.onErrorContainer : scheme.onSecondaryContainer;
    final double budgetTotal = budget.budget;
    final double progress = budgetTotal <= 0
        ? 1
        : (budget.spent / budgetTotal).clamp(0.0, 1.0).toDouble();
    final double leftToday = budget.leftForToday;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text("Safe to spend today",
            style: text.labelLarge?.copyWith(color: fg.withOpacity(0.8))),
        const SizedBox(height: 2),
        Text(
          formatGbp(budget.safeToSpendToday),
          key: const ValueKey("kerbSafeToSpend"),
          style: text.headlineMedium
              ?.copyWith(color: fg, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 2),
        Text(daysUntilPaydayText(budget),
            style: text.bodyMedium?.copyWith(color: fg)),
        if (budget.limitedByBalance && !budget.isOverspent) ...[
          const SizedBox(height: 4),
          Text(
            "Limited by your Monzo balance (${formatGbp(budget.balance! < 0 ? 0 : budget.balance!)} "
            "after money set aside)",
            key: const ValueKey("kerbLimitedByBalance"),
            style: text.bodySmall?.copyWith(color: fg),
          ),
        ],
        if (budget.isOverspent) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.error_rounded, size: 18, color: scheme.error),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  "Over budget by ${formatGbp(budget.overBy)} this pay period",
                  style: text.bodyMedium?.copyWith(
                      color: scheme.error, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ] else if (budget.spentToday > 0) ...[
          const SizedBox(height: 4),
          Text(
            leftToday >= 0
                ? "Left for today: ${formatGbp(leftToday)}"
                : "Over today's allowance by ${formatGbp(-leftToday)}",
            style: text.bodySmall?.copyWith(
                color: leftToday >= 0 ? fg : scheme.error,
                fontWeight: leftToday >= 0 ? null : FontWeight.bold),
          ),
        ],
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 8,
            color: budget.isOverspent ? scheme.error : scheme.primary,
            backgroundColor: fg.withOpacity(0.15),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          "${formatGbp(budget.spent)} spent of ${formatGbp(budgetTotal)} "
          "this pay period",
          style: text.bodySmall?.copyWith(color: fg.withOpacity(0.85)),
        ),
      ],
    );
  }
}

class _CapAlerts extends StatelessWidget {
  const _CapAlerts({required this.data});
  final HomeSummaryData data;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final NamedCapStatus c in data.overCaps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Icon(Icons.block_rounded, size: 18, color: scheme.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(c.name,
                      style: text.bodyLarge?.copyWith(
                          color: scheme.error, fontWeight: FontWeight.bold)),
                ),
                Text(
                  c.status.overBy > 0
                      ? "Over by ${formatGbp(c.status.overBy)}"
                      : "Cap reached",
                  style: text.bodyLarge?.copyWith(
                      color: scheme.error, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        for (final NamedCapStatus c in data.warningCaps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded,
                    size: 18, color: scheme.tertiary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(c.name,
                      style: text.bodyMedium
                          ?.copyWith(color: scheme.onSurface)),
                ),
                Text(
                  "${(c.status.fraction * 100).floor()}% · "
                  "${formatGbp(c.status.remaining)} left",
                  style: text.bodyMedium?.copyWith(color: scheme.tertiary),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
