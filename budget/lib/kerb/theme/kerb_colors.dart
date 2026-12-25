// Kerb: the home screen's own colours, in fixed light and dark sets. They
// don't come from the app's accent colour, so they never drift with it.
//
// Colour means kind everywhere: amber is a want, blue is a need (and anything
// you can press), cream is not sorted, rose is over the limit, green is money
// in. Every colour also has a word beside it. Contrast was checked for each
// text and background pair: at least 4.5 for text, 3 for bars and icons.

import 'package:flutter/material.dart';

class KerbColors {
  const KerbColors._({
    required this.page,
    required this.card,
    required this.ink,
    required this.ink2,
    required this.line,
    required this.want,
    required this.wantTint,
    required this.wantInk,
    required this.need,
    required this.needTint,
    required this.needInk,
    required this.unsorted,
    required this.unsortedTint,
    required this.unsortedInk,
    required this.income,
    required this.incomeTint,
    required this.alert,
    required this.alertTint,
    required this.alertInk,
    required this.action,
    required this.onAction,
    required this.actionTint,
    required this.actionInk,
  });

  final Color page, card, ink, ink2, line;
  final Color want, wantTint, wantInk;
  final Color need, needTint, needInk;
  final Color unsorted, unsortedTint, unsortedInk;
  final Color income, incomeTint;
  final Color alert, alertTint, alertInk;
  final Color action, onAction, actionTint, actionInk;

  static const KerbColors light = KerbColors._(
    page: Color(0xFFF1F4F6),
    card: Color(0xFFFFFFFF),
    ink: Color(0xFF1E2A32),
    ink2: Color(0xFF56636C),
    line: Color(0xFFE1E6EA),
    want: Color(0xFFB98040),
    wantTint: Color(0xFFF8EBDA),
    wantInk: Color(0xFF7E5218),
    need: Color(0xFF4F86B8),
    needTint: Color(0xFFE3EDF6),
    needInk: Color(0xFF2F618E),
    unsorted: Color(0xFF978D7A),
    unsortedTint: Color(0xFFF3ECDD),
    unsortedInk: Color(0xFF655B45),
    income: Color(0xFF3B6634),
    incomeTint: Color(0xFFE6F0E2),
    alert: Color(0xFFB5495F),
    alertTint: Color(0xFFF8E4E8),
    alertInk: Color(0xFF98364B),
    action: Color(0xFF3B6E9C),
    onAction: Color(0xFFFFFFFF),
    actionTint: Color(0xFFE3EDF6),
    actionInk: Color(0xFF2F618E),
  );

  static const KerbColors dark = KerbColors._(
    page: Color(0xFF11171B),
    card: Color(0xFF1B2328),
    ink: Color(0xFFEEF2F4),
    ink2: Color(0xFFA6B2BA),
    line: Color(0xFF2D373E),
    want: Color(0xFFCF9C60),
    wantTint: Color(0xFF3A2F20),
    wantInk: Color(0xFFEBC592),
    need: Color(0xFF6FA2CF),
    needTint: Color(0xFF21323F),
    needInk: Color(0xFFA3C6E6),
    unsorted: Color(0xFF9E947F),
    unsortedTint: Color(0xFF332F26),
    unsortedInk: Color(0xFFD9CDB2),
    income: Color(0xFFAFD3A6),
    incomeTint: Color(0xFF24352A),
    alert: Color(0xFFD98394),
    alertTint: Color(0xFF40272D),
    alertInk: Color(0xFFF0B3BF),
    action: Color(0xFF8DB5DA),
    onAction: Color(0xFF11222F),
    actionTint: Color(0xFF21323F),
    actionInk: Color(0xFFA3C6E6),
  );

  static KerbColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}
