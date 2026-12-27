// Cashew's screens still read ColorScheme.background.
// ignore_for_file: deprecated_member_use

import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double ratio(Color a, Color b) {
  final double x = a.computeLuminance(), y = b.computeLuminance();
  return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
}

void main() {
  for (final Brightness b in Brightness.values) {
    final KerbColors c =
        b == Brightness.dark ? KerbColors.dark : KerbColors.light;
    ColorScheme scheme({bool black = false}) => KerbColors.scheme(
        ColorScheme.fromSeed(seedColor: KerbColors.seed, brightness: b),
        blackBackground: black);

    test('text reads clearly, ${b.name}', () {
      final Map<String, (Color, Color)> pairs = {
        'ink on page': (c.ink, c.page),
        'ink on card': (c.ink, c.card),
        'ink2 on page': (c.ink2, c.page),
        'ink2 on card': (c.ink2, c.card),
        'ink2 on unsorted': (c.ink2, c.unsortedTint),
        'want': (c.wantInk, c.wantTint),
        'want on card': (c.wantInk, c.card),
        'need': (c.needInk, c.needTint),
        'need on card': (c.needInk, c.card),
        'unsorted': (c.unsortedInk, c.unsortedTint),
        'income': (c.income, c.incomeTint),
        'alert': (c.alertInk, c.alertTint),
        'action': (c.onAction, c.action),
        'link on page': (c.actionInk, c.page),
      };
      pairs.forEach((name, p) =>
          expect(ratio(p.$1, p.$2), greaterThanOrEqualTo(4.5), reason: name));
      for (final Color bar in [c.want, c.need, c.unsorted, c.alert]) {
        expect(ratio(bar, c.card), greaterThanOrEqualTo(3));
      }
    });

    test('every screen shares the home background, ${b.name}', () {
      expect(scheme().background, c.page);
      expect(scheme().secondary, c.action);
      expect(scheme(black: true).background, Colors.black);
    });
  }
}
