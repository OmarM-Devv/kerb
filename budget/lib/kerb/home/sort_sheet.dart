// Kerb: what opens when a payment or merchant on the home screen is tapped:
// need or want in one more tap, and the way to fix its category. Plain
// widgets; the hub does the saving.

import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';

enum SortAction { need, want, clear, category, payment }

/// Asks what to do with [name]. Null when he closes it.
Future<SortAction?> showSortSheet(BuildContext context,
        {required String name,
        required String detail,
        required Choice? kind,
        required bool guessed,
        bool canSort = true,
        String? category}) =>
    showModalBottomSheet<SortAction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: KerbColors.of(context).card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => SortSheet(
          name: name,
          detail: detail,
          kind: kind,
          guessed: guessed,
          canSort: canSort,
          category: category),
    );

class SortSheet extends StatelessWidget {
  const SortSheet(
      {super.key,
      required this.name,
      required this.detail,
      required this.kind,
      required this.guessed,
      this.canSort = true,
      this.category});

  final String name, detail;
  final Choice? kind;
  final bool guessed;

  /// False for money in, and for payments without a usable name.
  final bool canSort;

  /// The category of the one payment that was tapped. Null for a merchant.
  final String? category;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    final bool need = kind == Choice.need;
    final bool want = kind == Choice.want || kind == Choice.waste;
    Widget choice(String label, SortAction action, bool on, Color tint,
            Color ink) =>
        Semantics(
          selected: on,
          child: KerbButton(label,
              color: tint,
              ink: ink,
              ticked: on,
              onTap: () => _pick(context, action)),
        );
    final bool large = kerbLargeText(context);
    final List<Widget> choices = [
      choice('Need', SortAction.need, need, c.needTint, c.needInk),
      choice('Want', SortAction.want, want, c.wantTint, c.wantInk),
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            KerbText(name, 20, 26, bold: true, maxLines: large ? null : 2),
            KerbText(detail, 15, 20, color: c.ink2),
            if (canSort) ...[
              const SizedBox(height: 16),
              if (large) ...[
                choices.first,
                const SizedBox(height: 8),
                choices.last,
              ] else
                Row(children: [
                  Expanded(child: choices.first),
                  const SizedBox(width: 8),
                  Expanded(child: choices.last),
                ]),
              const SizedBox(height: 8),
              KerbText(
                  kind == null
                      ? 'Kerb isn’t sure about this one. '
                          'Your answer covers every payment here.'
                      : guessed
                          ? 'Kerb guessed this. '
                              'Your answer covers every payment here.'
                          : 'You chose this for every payment here.',
                  13,
                  17,
                  color: c.ink2),
              if (!guessed && kind != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Transform.translate(
                    offset: const Offset(-16, 0),
                    child: KerbButton('Let Kerb decide',
                        color: Colors.transparent,
                        ink: c.actionInk,
                        onTap: () => _pick(context, SortAction.clear)),
                  ),
                ),
            ],
            if (category != null) ...[
              const SizedBox(height: 8),
              KerbPlanRow(
                  title: 'Category',
                  value: category,
                  onTap: () => _pick(context, SortAction.category)),
              KerbPlanRow(
                  title: 'Edit payment',
                  detail: 'Amount, date, name or delete',
                  onTap: () => _pick(context, SortAction.payment)),
            ],
          ],
        ),
      ),
    );
  }

  void _pick(BuildContext context, SortAction action) =>
      Navigator.of(context).pop(action);
}
