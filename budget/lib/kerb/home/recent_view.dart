// Kerb: the latest payments on the home screen, by day. Plain widgets.

import 'package:budget/kerb/glance/glance_math.dart' show isMoneyMoved;
import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';

class RecentDay {
  RecentDay(this.day, this.entries, this.hidden);
  final DateTime day;
  final List<Entry> entries;

  /// More payments that day than there is room for.
  final int hidden;

  /// Null when some are hidden, as the rows wouldn't add up to it.
  int? get spent => hidden > 0 ? null : spend(entries);
}

/// Whole days, newest first, until there are at least [atLeast] payments. A
/// day never shows more than [perDay].
List<RecentDay> recentDays(Iterable<Entry> entries,
    {int atLeast = 5, int perDay = 10}) {
  final List<Entry> sorted = entries.where((e) => e.pence != 0).toList()
    ..sort((a, b) => b.when.compareTo(a.when));
  final List<RecentDay> days = [];
  int shown = 0, i = 0;
  while (i < sorted.length && shown < atLeast) {
    final DateTime day = dateOnly(sorted[i].when);
    final int from = i;
    while (i < sorted.length && isSameDay(sorted[i].when, day)) {
      i++;
    }
    final List<Entry> all = sorted.sublist(from, i);
    final List<Entry> some = all.take(perDay).toList();
    days.add(RecentDay(day, some, all.length - some.length));
    shown += some.length;
  }
  return days;
}

/// "Today", "Yesterday", then "Sun 14 Dec".
String dayName(DateTime day, DateTime now) => switch (daysBetween(day, now)) {
      0 => 'Today',
      1 => 'Yesterday',
      _ => formatShortDate(day),
    };

/// "Need", or "Likely need" while it's only Kerb's guess.
String kindWord(Choice? kind, {required bool guessed}) => switch (kind) {
      Choice.need => guessed ? 'Likely need' : 'Need',
      Choice.want || Choice.waste => guessed ? 'Likely want' : 'Want',
      null => 'Not sorted',
    };

class RecentCard extends StatelessWidget {
  const RecentCard(
      {super.key,
      required this.entries,
      required this.kindOf,
      this.guessed,
      required this.now,
      this.onTap,
      this.onSeeAll});

  final List<Entry> entries;
  final Choice? Function(Entry) kindOf;

  /// Kerb sorted this one itself, so say so.
  final bool Function(Entry)? guessed;
  final DateTime now;

  /// Opens a payment, to sort or correct it.
  final ValueChanged<Entry>? onTap;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    Widget row(Entry e, {required bool first}) {
      final VoidCallback? open = onTap == null ? null : () => onTap!(e);
      if (e.pence > 0) {
        return KerbRow(
            name: e.name,
            detail: 'Money in',
            pence: e.pence,
            colors: (tint: c.incomeTint, ink: c.income),
            moneyIn: true,
            first: first,
            onTap: open);
      }
      final Choice? kind = kindOf(e);
      final String word = kindWord(kind, guessed: guessed?.call(e) ?? false);
      return KerbRow(
          name: e.name,
          // A transfer isn't spending, so there's nothing to sort.
          detail: kind == null && isMoneyMoved(e)
              ? e.category
              : '${e.category} · $word',
          pence: e.spent,
          colors: kindColors(c, kind),
          first: first,
          onTap: open);
    }

    return KerbCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const KerbHeading('Recent'),
          for (final RecentDay d in recentDays(entries)) ...[
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 2),
              child: MergeSemantics(
                child: Row(children: [
                  Expanded(
                      child: KerbText(dayName(d.day, now), 13, 17,
                          bold: true, color: c.ink2)),
                  if (d.spent != null)
                    KerbText(formatGbp(d.spent! / 100), 13, 17,
                        bold: true, color: c.ink2),
                ]),
              ),
            ),
            for (final Entry e in d.entries)
              row(e, first: e == d.entries.first),
          ],
          KerbMoreRow('See all', onTap: onSeeAll),
        ],
      ),
    );
  }
}
