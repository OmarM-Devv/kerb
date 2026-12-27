// Kerb: the app's colours, in fixed light and dark sets, taken from the logo
// (mint 69E9BD on deep teal 062C2A) and toned down.
//
// Colour means kind: teal is a need (and anything you can press), amber is a
// want, grey is not sorted, rose is over the limit. Amber isn't in the logo:
// it's there so that wants stand out. Every colour also has a word beside it.
// Contrast was checked for each text and background pair: at least 4.5 for
// text, 3 for bars and icons.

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
    page: Color(0xFFEFF4F2),
    card: Color(0xFFFFFFFF),
    ink: Color(0xFF0F2B28),
    ink2: Color(0xFF4F6562),
    line: Color(0xFFDDE6E3),
    want: Color(0xFFB98040),
    wantTint: Color(0xFFF8EBDA),
    wantInk: Color(0xFF7E5218),
    need: Color(0xFF2E8A74),
    needTint: Color(0xFFDDF0E9),
    needInk: Color(0xFF1C5F50),
    unsorted: Color(0xFF84908D),
    unsortedTint: Color(0xFFECF0EF),
    unsortedInk: Color(0xFF55625F),
    income: Color(0xFF1C5F50),
    incomeTint: Color(0xFFE6EFEC),
    alert: Color(0xFFB5495F),
    alertTint: Color(0xFFF8E4E8),
    alertInk: Color(0xFF98364B),
    action: Color(0xFF1F6F5E),
    onAction: Color(0xFFFFFFFF),
    actionTint: Color(0xFFDDF0E9),
    actionInk: Color(0xFF1C5F50),
  );

  static const KerbColors dark = KerbColors._(
    page: Color(0xFF071D1C),
    card: Color(0xFF0D2B29),
    ink: Color(0xFFEAF4F1),
    ink2: Color(0xFF9DB5B0),
    line: Color(0xFF1E403D),
    want: Color(0xFFD0A068),
    wantTint: Color(0xFF3A3020),
    wantInk: Color(0xFFEBC592),
    need: Color(0xFF5DB89B),
    needTint: Color(0xFF15433C),
    needInk: Color(0xFF9ADCC6),
    unsorted: Color(0xFF8A9B97),
    unsortedTint: Color(0xFF233937),
    unsortedInk: Color(0xFFC9D5D2),
    income: Color(0xFF9ADCC6),
    incomeTint: Color(0xFF1C3B37),
    alert: Color(0xFFD98394),
    alertTint: Color(0xFF44292F),
    alertInk: Color(0xFFF0B3BF),
    action: Color(0xFF78CDB0),
    onAction: Color(0xFF06231F),
    actionTint: Color(0xFF15433C),
    actionInk: Color(0xFF9ADCC6),
  );

  static KerbColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  /// The accent the rest of the app is built from. While it's the one in use,
  /// every screen gets these colours; a colour he picks himself wins.
  static const Color seed = Color(0xFF1F6F5E);

  /// [base] with Kerb's own colours where they differ from Material's guess.
  static ColorScheme scheme(ColorScheme base, {bool blackBackground = false}) {
    final KerbColors c = base.brightness == Brightness.dark ? dark : light;
    final Color page = blackBackground ? Colors.black : c.page;
    return base.copyWith(
      primary: c.action,
      onPrimary: c.onAction,
      primaryContainer: c.actionTint,
      onPrimaryContainer: c.actionInk,
      secondary: c.action,
      onSecondary: c.onAction,
      secondaryContainer: c.needTint,
      onSecondaryContainer: c.actionInk,
      // Cashew's screens still read these two names.
      // ignore: deprecated_member_use
      background: page,
      // ignore: deprecated_member_use
      onBackground: c.ink,
      surface: page,
      onSurface: c.ink,
      onSurfaceVariant: c.ink2,
      surfaceContainerLow: c.card,
      surfaceContainer: c.card,
      surfaceContainerHigh: c.card,
      surfaceContainerHighest: c.unsortedTint,
      surfaceTint: c.action,
    );
  }

  /// Cashew's own named greys, in Kerb's colours.
  static Map<String, Color> cashewColors(Brightness brightness) {
    final KerbColors c = brightness == Brightness.dark ? dark : light;
    return {
      "textLight": c.ink2,
      "lightDarkAccent": c.unsortedTint,
      "lightDarkAccentHeavyLight": c.card,
      "lightDarkAccentHeavy": c.line,
      "canvasContainer": c.line,
      "dividerColor": c.line,
      "standardContainerColor": c.card,
    };
  }
}
