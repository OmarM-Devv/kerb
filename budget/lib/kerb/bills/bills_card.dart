// Kerb: "Bills before payday" on the Kerb tab.

import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:flutter/material.dart';

String _money(int pence) => formatGbpCompact(pence / 100);

class BillsCard extends StatelessWidget {
  const BillsCard(
      {super.key,
      required this.plan,
      this.shortfall,
      this.spotted = const [],
      this.missing = 0,
      this.onTap});

  /// Null until payday is set up.
  final BillPlan? plan;
  final Shortfall? shortfall;

  /// Payments Kerb expects from past ones. They are held back like the listed
  /// bills, so they are shown with them.
  final List<BillDue> spotted;

  /// How many of [spotted] should have left by now.
  final int missing;
  final VoidCallback? onTap;

  static const int _shown = 4;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final BillPlan? p = plan;
    final List<BillDue> unpaid = [...?p?.unpaid, if (p != null) ...spotted]
      ..sort((a, b) => a.due.compareTo(b.due));
    // Unpaid first: they are what matters. Then the latest paid ones.
    final List<BillDue> rows = [
      ...unpaid,
      ...?p?.dues.where((d) => d.settled).toList().reversed
    ];
    final Shortfall? short = shortfall;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(
                    child:
                        Text("Bills before payday", style: text.titleMedium)),
                const Icon(Icons.chevron_right),
              ]),
              if (short != null) ...[
                const SizedBox(height: 4),
                Text(
                  "Short by ${_money(short.pence)} before payday",
                  key: const ValueKey("kerbShortfall"),
                  style: text.titleMedium?.copyWith(
                      color: scheme.error, fontWeight: FontWeight.bold),
                ),
                Text(
                  "Not enough for ${short.first.bill.name} "
                  "(${_money(short.first.pence)}) "
                  "on ${formatShortDate(short.first.due)}",
                  style: text.bodyMedium?.copyWith(color: scheme.error),
                ),
              ],
              const SizedBox(height: 4),
              if (p == null)
                const Text("Set up your payday first, then list your bills.")
              else if (rows.isEmpty)
                const Text("Add rent and other fixed payments so safe to "
                    "spend leaves money for them.")
              else ...[
                Text(unpaid.isEmpty
                    ? "Nothing left to pay before "
                        "${formatShortDate(p.payday)}"
                    : "${_money(unpaid.fold(0, (n, d) => n + d.pence))} still to leave before "
                        "${formatShortDate(p.payday)}"),
              ],
              if (p != null && p.toCheck.length + missing > 0) ...[
                const SizedBox(height: 4),
                Text(
                  p.toCheck.length + missing == 1
                      ? "Tap to check 1 bill. It’s held back until you do."
                      : "Tap to check ${p.toCheck.length + missing} bills. "
                          "They’re held back until you do.",
                  key: const ValueKey("kerbBillsToCheck"),
                  style: text.bodyMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ],
              if (rows.isNotEmpty) ...[
                const SizedBox(height: 4),
                for (final BillDue d in rows.take(_shown)) _row(context, d),
                if (rows.length > _shown)
                  Text("+ ${rows.length - _shown} more",
                      style: text.bodySmall),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, BillDue d) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Icon(d.settled ? Icons.check_circle_rounded : Icons.schedule_rounded,
            size: 18, color: d.settled ? scheme.primary : scheme.outline),
        const SizedBox(width: 8),
        Expanded(child: Text(d.bill.name, overflow: TextOverflow.ellipsis)),
        Text(
            d.settled
                ? "Paid"
                : d.maybe != null
                    ? "Is it paid?"
                    : d.lateOn(plan!.today)
                    ? "Late · ${formatShortDate(d.due)}"
                    : formatShortDate(d.due),
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(width: 12),
        Text(_money(d.pence)),
      ]),
    );
  }
}
