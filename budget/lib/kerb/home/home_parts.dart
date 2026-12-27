// Kerb: the pieces every home card is built from. Plain widgets.

import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';

/// Half the 12 between cards, matching the bills and emergency fund cards.
const EdgeInsets kerbCardMargin =
    EdgeInsets.symmetric(horizontal: 14, vertical: 6);

class KerbCard extends StatelessWidget {
  const KerbCard(
      {super.key,
      required this.child,
      this.onTap,
      this.color,
      this.radius = 20,
      this.margin = kerbCardMargin,
      this.padding = const EdgeInsets.all(16)});

  final Widget child;
  final VoidCallback? onTap;
  final Color? color;
  final double radius;
  final EdgeInsets margin, padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: margin,
        child: Material(
          color: color ?? KerbColors.of(context).card,
          borderRadius: BorderRadius.circular(radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
              onTap: onTap, child: Padding(padding: padding, child: child)),
        ),
      );
}

/// Drawn so the arrow itself, not its box, ends at the card's edge.
class KerbChevron extends StatelessWidget {
  const KerbChevron({super.key});
  @override
  Widget build(BuildContext context) => Transform.translate(
      offset: const Offset(6, 0),
      child: Icon(Icons.chevron_right_rounded,
          size: 20, color: KerbColors.of(context).ink2));
}

class KerbLine extends StatelessWidget {
  const KerbLine({super.key});
  @override
  Widget build(BuildContext context) =>
      Container(height: 1, color: KerbColors.of(context).line);
}

/// A card heading with a small note on the right, or below it in large text.
class KerbHeading extends StatelessWidget {
  const KerbHeading(this.title, {super.key, this.note});
  final String title;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final Widget heading = KerbText(title, 17, 22, bold: true);
    if (note == null) return heading;
    final Widget side =
        KerbText(note!, 13, 17, color: KerbColors.of(context).ink2);
    if (kerbLargeText(context)) {
      return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [heading, side]);
    }
    return Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(child: heading),
          const SizedBox(width: 12),
          side,
        ]);
  }
}

/// Row colours for a kind. Null is not sorted; waste counts as a want.
({Color tint, Color ink}) kindColors(KerbColors c, Choice? kind) =>
    switch (kind) {
      Choice.need => (tint: c.needTint, ink: c.needInk),
      Choice.want || Choice.waste => (tint: c.wantTint, ink: c.wantInk),
      null => (tint: c.unsortedTint, ink: c.unsortedInk),
    };

final RegExp _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// One payment or merchant: a lettered tile, a name, a small second line and
/// an amount. Letters rather than logos: the ledger has no logos, and they
/// would be other people's artwork.
class KerbRow extends StatelessWidget {
  const KerbRow({
    super.key,
    required this.name,
    required this.detail,
    required this.pence,
    required this.colors,
    this.moneyIn = false,
    this.first = false,
    this.onTap,
  });

  final String name, detail;
  final int pence;
  final ({Color tint, Color ink}) colors;
  final bool moneyIn;

  /// No line above.
  final bool first;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    final bool large = kerbLargeText(context);
    final Widget amount = KerbAmount(pence, 17, 22,
        plus: moneyIn,
        color: moneyIn ? c.income : null,
        alignment: large
            ? AlignmentDirectional.centerStart
            : AlignmentDirectional.centerEnd);
    final Widget words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        KerbText(name, 16, 21, maxLines: large ? 2 : 1),
        KerbText(detail, 13, 17, color: c.ink2, maxLines: large ? null : 1),
        if (large) amount,
      ],
    );
    return Semantics(
      container: true,
      button: onTap != null,
      onTap: onTap,
      label: '$name, $detail, ${moneyIn ? '+' : ''}${formatGbp(pence / 100)}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: colors.tint, borderRadius: BorderRadius.circular(10)),
            child: KerbText(
                (_letter.stringMatch(name) ?? name.characters.first)
                    .toUpperCase(),
                15,
                20,
                bold: true,
                color: colors.ink,
                scaler: TextScaler.noScaling),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 56),
              padding: EdgeInsets.symmetric(vertical: large ? 8 : 6),
              decoration: first
                  ? null
                  : BoxDecoration(
                      border: Border(top: BorderSide(color: c.line))),
              child: large
                  ? words
                  : Row(children: [
                      Expanded(child: words),
                      const SizedBox(width: 12),
                      ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 150),
                          child: amount),
                    ]),
            ),
          ),
        ]),
      ),
    );
  }
}

/// The last row of a card: words that open something, maybe an amount.
class KerbMoreRow extends StatelessWidget {
  const KerbMoreRow(this.label, {super.key, this.pence, this.onTap});
  final String label;
  final int? pence;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bool large = kerbLargeText(context);
    final Widget words = KerbText(label, 15, 20,
        bold: true, color: KerbColors.of(context).actionInk);
    final Widget? amount = pence == null
        ? null
        : KerbAmount(pence!, 17, 22,
            alignment: large
                ? AlignmentDirectional.centerStart
                : AlignmentDirectional.centerEnd);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: EdgeInsets.symmetric(vertical: large ? 8 : 0),
            decoration: BoxDecoration(
                border: Border(
                    top: BorderSide(color: KerbColors.of(context).line))),
            alignment: AlignmentDirectional.centerStart,
            child: large
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [words, if (amount != null) amount])
                : Row(children: [
                    Expanded(child: words),
                    if (amount != null)
                      ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 150),
                          child: amount),
                  ]),
          ),
        ),
      ),
    );
  }
}

/// A row that opens a page, with an optional second line and value.
class KerbPlanRow extends StatelessWidget {
  const KerbPlanRow(
      {super.key,
      required this.title,
      this.detail,
      this.value,
      this.alert = false,
      this.first = false,
      this.onTap});

  final String title;
  final String? detail, value;

  /// Over the limit: the value turns rose.
  final bool alert, first;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    final bool large = kerbLargeText(context);
    final Widget? amount = value == null
        ? null
        : KerbText(value!, 15, 20,
            bold: true,
            color: alert ? c.alertInk : null,
            align: large ? null : TextAlign.end);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: EdgeInsets.symmetric(vertical: large ? 8 : 6),
            decoration: first
                ? null
                : BoxDecoration(border: Border(top: BorderSide(color: c.line))),
            child: Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KerbText(title, 16, 21),
                      if (detail != null)
                        KerbText(detail!, 13, 17, color: c.ink2),
                      if (large && amount != null) amount,
                    ]),
              ),
              if (!large && amount != null) ...[
                const SizedBox(width: 12),
                // Never more than half, or a small phone runs out of room.
                ConstrainedBox(
                    constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * 0.45),
                    child: amount),
              ],
              const SizedBox(width: 4),
              const KerbChevron(),
            ]),
          ),
        ),
      ),
    );
  }
}

class KerbButton extends StatelessWidget {
  const KerbButton(this.label,
      {super.key,
      required this.color,
      required this.ink,
      this.width,
      this.ticked = false,
      this.onTap});
  final String label;
  final Color color, ink;
  final double? width;

  /// The answer it has now.
  final bool ticked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          button: true,
          child: Material(
            color: color,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Container(
                width: width,
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (ticked) ...[
                      Icon(Icons.check_rounded, size: 18, color: ink),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                        child: KerbText(label, 16, 22,
                            bold: true, color: ink, align: TextAlign.center)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}
