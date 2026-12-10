// Kerb: money parsing and formatting for GBP. Pure Dart, unit-tested.

/// Parses a money string the way people and iOS Shortcuts write it and returns
/// its magnitude (always >= 0, rounded to the penny), or null if it isn't a
/// usable amount.
///
/// Accepts "£3.40", "3.40", "3,40", "GBP 3.40", "3.40 GBP", "-£3.40",
/// "£1,234.56", "1.234,56", "(3.40)", with or without (non-breaking) spaces.
/// A lone comma followed by exactly three digits ("1,234") is a thousands
/// separator; followed by one or two digits ("3,40") it is a decimal comma.
double? parseMoneyMagnitude(String? raw) {
  if (raw == null) return null;
  String s = raw.trim();
  if (s.isEmpty) return null;
  // Currency words and symbols, signs, brackets and every kind of space.
  s = s.replaceAll(RegExp(r"gbp|pounds?|sterling", caseSensitive: false), "");
  s = s.replaceAll(RegExp(r"[£$€\s  '()+\-−]"), "");
  if (s.isEmpty) return null;
  if (!RegExp(r"^[0-9.,]+$").hasMatch(s)) return null;
  if (!RegExp(r"[0-9]").hasMatch(s)) return null;

  final int lastDot = s.lastIndexOf(".");
  final int lastComma = s.lastIndexOf(",");
  String normalised;
  if (lastDot >= 0 && lastComma >= 0) {
    // Both present: whichever comes last is the decimal separator.
    if (lastDot > lastComma) {
      normalised = s.replaceAll(",", "");
    } else {
      normalised = s.replaceAll(".", "").replaceAll(",", ".");
    }
  } else if (lastComma >= 0) {
    if (RegExp(r"^\d{1,3}(,\d{3})+$").hasMatch(s)) {
      normalised = s.replaceAll(",", "");
    } else if (RegExp(r"^\d*,\d{1,2}$").hasMatch(s)) {
      normalised = s.replaceAll(",", ".");
    } else {
      return null;
    }
  } else if (lastDot >= 0) {
    if (RegExp(r"^\d{1,3}(\.\d{3}){2,}$").hasMatch(s)) {
      // "1.234.567": dots as thousands separators.
      normalised = s.replaceAll(".", "");
    } else if (RegExp(r"^\d*\.\d+$").hasMatch(s)) {
      normalised = s;
    } else {
      return null;
    }
  } else {
    normalised = s;
  }
  if (normalised.startsWith(".")) normalised = "0$normalised";
  final double? value = double.tryParse(normalised);
  if (value == null || value.isNaN || value.isInfinite) return null;
  return (value * 100).round() / 100;
}

/// "£1,234.56", "-£3.40". Locale-independent on purpose.
String formatGbp(double amount, {bool showPence = true}) {
  final bool negative = amount < 0 && (amount * 100).round() != 0;
  final int pence = (amount.abs() * 100).round();
  final int pounds = pence ~/ 100;
  final String poundsText = pounds
      .toString()
      .replaceAllMapped(RegExp(r"\B(?=(\d{3})+(?!\d))"), (_) => ",");
  final String penceText = (pence % 100).toString().padLeft(2, "0");
  return "${negative ? "-" : ""}£$poundsText${showPence ? ".$penceText" : ""}";
}

/// Like [formatGbp] but drops ".00" for whole pounds: "£50", "£12.50".
String formatGbpCompact(double amount) {
  final int pence = (amount.abs() * 100).round();
  return formatGbp(amount, showPence: pence % 100 != 0);
}
