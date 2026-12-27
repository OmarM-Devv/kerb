// Kerb: "Spent on wants", the first card on the home screen, and what stands
// in its place before there is anything to show. Plain widgets: data and
// callbacks in, no database.

import 'dart:math' as math;

import 'package:budget/kerb/glance/glance_model.dart';
import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';

/// Spending, but none of it known to be a want yet. The card must not say
/// £0.00 then: that would read as "nothing wasted".
bool nothingSorted(GlanceData d) => d.wantPence == 0 && d.unsortedPence > 0;

/// "£32 more than at this point last period".
String? comparisonText(GlanceData d) {
  final int? last = d.wantAtSamePointLastPeriodPence;
  if (last == null) return null;
  final int gap = d.wantPence - last;
  if (gap.abs() < 100) return 'About the same as at this point last period';
  return '${wholePounds(gap.abs())} ${gap > 0 ? 'more' : 'less'} '
      'than at this point last period';
}

/// Widths of the split bar's parts, by share, none under [min].
List<double> splitWidths(List<int> pence, double width,
    {double gap = 3, double min = 4}) {
  final int total = pence.fold(0, (a, b) => a + b);
  final double room = width - gap * (pence.length - 1);
  final List<double> parts = [
    for (final int p in pence) math.max(min, room * p / total)
  ];
  final double extra = parts.fold<double>(0, (a, b) => a + b) - room;
  if (extra > 0) parts[parts.indexOf(parts.reduce(math.max))] -= extra;
  return parts;
}

class WantsCard extends StatefulWidget {
  const WantsCard(
      {super.key,
      required this.data,
      this.shown = 4,
      this.asking = false,
      this.onMerchant,
      this.onSort,
      this.onReview});

  final GlanceData data;

  /// How many wants to list before "4 more wants".
  final int shown;

  /// The need-or-want question is on screen below.
  final bool asking;

  /// Opens a merchant, to change what it's sorted as.
  final ValueChanged<Merchant>? onMerchant;

  /// Opens the list of merchants to sort, and the year review.
  final VoidCallback? onSort, onReview;

  @override
  State<WantsCard> createState() => _WantsCardState();
}

class _WantsCardState extends State<WantsCard> {
  /// He tapped "4 more wants".
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final GlanceData data = widget.data;
    final int shown = _all ? data.topWants.length : widget.shown;
    final bool asking = widget.asking;
    final VoidCallback? onReview = widget.onReview;
    final bool unsorted = nothingSorted(data);
    final bool large = kerbLargeText(context);
    final List<Merchant> top = data.topWants.take(shown).toList();
    final List<Merchant> rest = data.topWants.skip(shown).toList();

    final Widget? list = top.isEmpty
        ? null
        : Column(children: [
            const SizedBox(height: 10),
            const KerbLine(),
            for (final Merchant m in top)
              KerbRow(
                name: m.name,
                detail: paymentCount(m.visits.length),
                pence: m.total,
                colors: kindColors(KerbColors.of(context), Choice.want),
                first: m == top.first,
                onTap: widget.onMerchant == null
                    ? null
                    : () => widget.onMerchant!(m),
              ),
            KerbMoreRow(
              rest.isEmpty
                  ? 'See all in Review'
                  : rest.length == 1
                      ? '1 more want'
                      : '${rest.length} more wants',
              pence: rest.isEmpty
                  ? null
                  : rest.fold<int>(0, (n, m) => n + m.total),
              onTap: rest.isEmpty ? onReview : () => setState(() => _all = true),
            ),
          ]);

    final String? words = !data.hasData
        ? 'No spending yet this period'
        : unsorted
            ? 'Kerb can’t tell your wants from your needs yet.'
                '${asking ? ' Start with the one below.' : ''}'
            : data.wantPence == 0 && data.needPence > 0
                ? 'Everything so far is a need'
                : comparisonText(data);
    final List<Widget> split = [
      if (words != null)
        Padding(
            padding: EdgeInsets.only(top: large && list != null ? 12 : 4),
            child: KerbText(words, 15, 20)),
      if (data.hasData && data.spentPence > 0) ...[
        const SizedBox(height: 14),
        _SplitBar(data),
        const SizedBox(height: 8),
        _Key(data),
      ],
      // Nothing listed and nothing to answer, so offer the way to sort them.
      if (unsorted && !asking) ...[
        const SizedBox(height: 10),
        KerbMoreRow('Sort them yourself', onTap: widget.onSort),
      ],
    ];

    final bool endsInRow = (list != null && !large) || (unsorted && !asking);
    return KerbCard(
      padding: EdgeInsets.fromLTRB(16, 16, 16, endsInRow ? 4 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KerbHeading(unsorted ? 'Not sorted yet' : 'Spent on wants',
              note: 'Since ${dayAndMonth(data.period.start)}'),
          const SizedBox(height: 4),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: KerbAmount(
                unsorted ? data.unsortedPence : data.wantPence, 46, 51,
                key: const ValueKey('kerbWantsFigure'),
                small: 0.62,
                maxScale: 1.4,
                alignment: AlignmentDirectional.centerStart),
          ),
          if (large && list != null) list,
          ...split,
          if (!large && list != null) list,
        ],
      ),
    );
  }
}

/// "28 Nov".
String dayAndMonth(DateTime d) =>
    formatShortDate(d).split(' ').skip(1).join(' ');

class _SplitBar extends StatelessWidget {
  const _SplitBar(this.data);
  final GlanceData data;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    final List<({int pence, BoxDecoration look})> parts = [
      (pence: data.wantPence, look: _swatch(c.want)),
      (pence: data.needPence, look: _swatch(c.need)),
      (pence: data.unsortedPence, look: _unsortedSwatch(c)),
    ].where((p) => p.pence > 0).toList();
    return Semantics(
      container: true,
      label: 'Wants ${wholePounds(data.wantPence)}, '
          'needs ${wholePounds(data.needPence)}'
          '${data.unsortedPence > 0 ? ', not sorted ${wholePounds(data.unsortedPence)}' : ''}',
      child: SizedBox(
        height: 12,
        child: LayoutBuilder(builder: (context, box) {
          final List<double> widths =
              splitWidths([for (final p in parts) p.pence], box.maxWidth);
          return Row(children: [
            for (int i = 0; i < parts.length; i++) ...[
              if (i > 0) const SizedBox(width: 3),
              Container(
                  width: widths[i], height: 12, decoration: parts[i].look),
            ],
          ]);
        }),
      ),
    );
  }
}

BoxDecoration _swatch(Color color, [double radius = 4]) =>
    BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius));

BoxDecoration _unsortedSwatch(KerbColors c, [double radius = 4]) =>
    BoxDecoration(
        color: c.unsortedTint,
        border: Border.all(color: c.unsorted, width: 1.5),
        borderRadius: BorderRadius.circular(radius));

class _Key extends StatelessWidget {
  const _Key(this.data);
  final GlanceData data;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    Widget item(String label, int pence, BoxDecoration look) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 10, height: 10, decoration: look),
            const SizedBox(width: 6),
            Flexible(child: KerbText('$label ', 13, 17)),
            KerbText(wholePounds(pence), 13, 17, bold: true),
          ],
        );
    final List<Widget> items = [
      item('Wants', data.wantPence, _swatch(c.want, 3)),
      item('Needs', data.needPence, _swatch(c.need, 3)),
      if (data.unsortedPence > 0)
        item('Not sorted', data.unsortedPence, _unsortedSwatch(c, 3)),
    ];
    // The bar above already reads these out.
    return ExcludeSemantics(
      child: kerbLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: items)
          : Wrap(spacing: 16, runSpacing: 2, children: items),
    );
  }
}

/// Grey shapes while there is nothing true to show: never a number.
class WaitingCard extends StatelessWidget {
  const WaitingCard({super.key, this.importing = false});

  /// The first import is running; otherwise the page is only opening.
  final bool importing;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    Widget shape({double? width, required double height, double radius = 6}) =>
        Container(
            width: width, height: height, decoration: _swatch(c.line, radius));
    return KerbCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (importing) ...[
            const KerbHeading('Bringing in your payments'),
            const SizedBox(height: 2),
            KerbText('This can take a few minutes the first time.', 13, 17,
                color: c.ink2),
            const SizedBox(height: 12),
          ],
          Semantics(
            label: importing ? null : 'Loading',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!importing) ...[
                  shape(width: 120, height: 16),
                  const SizedBox(height: 12),
                ],
                shape(width: 180, height: 44),
                const SizedBox(height: 12),
                shape(height: 12),
                for (int i = 0; i < 3; i++)
                  SizedBox(
                    height: 56,
                    child: Row(children: [
                      shape(width: 36, height: 36, radius: 10),
                      const SizedBox(width: 12),
                      Expanded(child: shape(height: 14)),
                      const SizedBox(width: 12),
                      shape(width: 56, height: 14),
                    ]),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class ConnectCard extends StatelessWidget {
  const ConnectCard(
      {super.key,
      this.finishing = false,
      this.onConnect,
      this.onImport,
      this.onSkip});

  /// Already part way through connecting.
  final bool finishing;
  final VoidCallback? onConnect, onImport;

  /// He'd rather add payments himself.
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    return KerbCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const KerbHeading('See what goes on wants'),
          const SizedBox(height: 4),
          const KerbText(
              'Connect your bank and Kerb splits your spending into needs and '
              'wants. Kerb only reads your payments.',
              15,
              20),
          const SizedBox(height: 12),
          KerbButton(finishing ? 'Finish connecting' : 'Connect your bank',
              color: c.action, ink: c.onAction, onTap: onConnect),
          KerbButton('Import a statement instead',
              color: Colors.transparent, ink: c.actionInk, onTap: onImport),
          if (onSkip != null)
            KerbButton('I’ll add payments myself',
                color: Colors.transparent, ink: c.actionInk, onTap: onSkip),
        ],
      ),
    );
  }
}

/// Above everything when the payments are out of date.
class StaleStrip extends StatelessWidget {
  const StaleStrip(
      {super.key,
      required this.lastUpdated,
      required this.button,
      this.onTap});

  /// Null when nothing has ever come in.
  final DateTime? lastUpdated;

  /// What gets newer payments: connecting again, or only a sync.
  final String button;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    final DateTime? at = lastUpdated;
    String two(int n) => n.toString().padLeft(2, '0');
    final Widget words = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          KerbText(
              at == null
                  ? 'Not updated yet'
                  : 'Last updated ${formatShortDate(at)}, '
                      '${two(at.hour)}:${two(at.minute)}',
              15,
              20,
              bold: true),
          KerbText(
              at == null
                  ? 'Payments from your bank are missing.'
                  : 'Newer payments are missing.',
              13,
              17,
              color: c.ink2),
        ]);
    final Widget action = KerbButton(button,
        color: c.action, ink: c.onAction, onTap: onTap);
    return KerbCard(
      color: c.unsortedTint,
      radius: 14,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: kerbLargeText(context)
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              words,
              const SizedBox(height: 12),
              action,
            ])
          : Row(children: [
              Expanded(child: words),
              const SizedBox(width: 12),
              action,
            ]),
    );
  }
}
