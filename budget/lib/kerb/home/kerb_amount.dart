// Kerb: text on the home screen. KerbAmount draws the £ and pence smaller
// than the pounds, so the eye lands on the pounds.

import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';

/// Text this much larger than normal gets the stacked layout.
bool kerbLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.35;

/// "£1,234", rounded to the nearest pound.
String wholePounds(int pence) =>
    formatGbp((pence / 100).roundToDouble(), showPence: false);

/// "1 payment", "7 payments".
String paymentCount(int n) => n == 1 ? '1 payment' : '$n payments';

TextStyle kerbStyle(BuildContext context, double size, double line,
        {bool bold = false, Color? color}) =>
    TextStyle(
      fontSize: size,
      height: line / size,
      leadingDistribution: TextLeadingDistribution.even,
      letterSpacing: 0,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      color: color ?? KerbColors.of(context).ink,
    );

/// Avenir sits high in its line. Cashew's TextFont moves it down by a tenth
/// of the font size; this does the same.
class _Nudge extends StatelessWidget {
  const _Nudge(this.size, this.scaler, this.child);
  final double size;
  final TextScaler scaler;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      DefaultTextStyle.of(context).style.fontFamily == 'Avenir'
          ? Transform.translate(
              offset: Offset(0, scaler.scale(size) * 0.1), child: child)
          : child;
}

/// Plain text in the home screen's style: [size] over [line], 400 or 700.
class KerbText extends StatelessWidget {
  const KerbText(this.text, this.size, this.line,
      {super.key,
      this.bold = false,
      this.color,
      this.maxLines,
      this.align,
      this.scaler});

  final String text;
  final double size, line;
  final bool bold;
  final Color? color;
  final int? maxLines;
  final TextAlign? align;
  final TextScaler? scaler;

  @override
  Widget build(BuildContext context) {
    final TextScaler scale = scaler ?? MediaQuery.textScalerOf(context);
    return _Nudge(
      size,
      scale,
      Text(text,
          maxLines: maxLines,
          overflow: maxLines == null ? null : TextOverflow.ellipsis,
          textAlign: align,
          textScaler: scale,
          style: kerbStyle(context, size, line, bold: bold, color: color)),
    );
  }
}

/// "£186.40" on one line, shrinking if there isn't room for it.
class KerbAmount extends StatelessWidget {
  const KerbAmount(this.pence, this.size, this.line,
      {super.key,
      this.small = 0.8,
      this.plus = false,
      this.color,
      this.maxScale,
      this.alignment = AlignmentDirectional.centerEnd});

  final int pence;
  final double size, line;

  /// Size of the £ and pence, as a share of the pounds.
  final double small;
  final bool plus;
  final Color? color;

  /// The most the system text size may enlarge it.
  final double? maxScale;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    final TextScaler scale = MediaQuery.textScalerOf(context)
        .clamp(maxScaleFactor: maxScale ?? double.infinity);
    final String text = formatGbp(pence / 100);
    final int pound = text.indexOf('£'), dot = text.indexOf('.');
    final TextStyle tail = TextStyle(fontSize: size * small);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: _Nudge(
        size,
        scale,
        Text.rich(
          TextSpan(children: [
            TextSpan(text: '${text.substring(0, pound)}${plus ? '+' : ''}'),
            TextSpan(text: '£', style: tail),
            TextSpan(text: text.substring(pound + 1, dot)),
            TextSpan(text: text.substring(dot), style: tail),
          ]),
          maxLines: 1,
          softWrap: false,
          textScaler: scale,
          style: kerbStyle(context, size, line, bold: true, color: color),
        ),
      ),
    );
  }
}
