// Kerb: dedupe between instant Apple Pay (Shortcuts) logs and later Monzo
// transactions, so the same purchase never counts twice.
//
// Pure Dart, no Flutter or database imports, so it is unit-tested directly.
//
// A match needs all three:
//   1. the same amount to the penny (Apple Pay reports what Monzo later
//      settles for normal card payments; pending vs settled amounts that
//      differ, e.g. hotel or fuel pre-auths, are deliberately NOT merged);
//   2. times within [window] of each other (default 36 hours: Monzo's
//      `created` is the authorisation time, which is normally seconds after
//      the Apple Pay tap, but this tolerates a phone that was offline);
//   3. a "similar" merchant (see [merchantsSimilar]), or either side having no
//      merchant at all.
// Each existing entry can absorb at most one incoming entry, and the closest
// in time wins.

class DedupeEntry {
  const DedupeEntry({
    required this.id,
    required this.amount,
    required this.time,
    required this.merchant,
    required this.source,
  });

  /// Stable id: transactionPk in the app DB, or Monzo transaction id.
  final String id;

  /// Signed amount in major units (pounds); spending is negative.
  final double amount;
  final DateTime time;
  final String merchant;

  /// "applePay", "monzo", "manual" ...
  final String source;

  int get pence => (amount * 100).round();
}

const Duration defaultDedupeWindow = Duration(hours: 36);

/// Returns the existing entry that [incoming] duplicates, or null.
/// Entries from the same [DedupeEntry.source] as [incoming] are ignored
/// (two genuine £3.50 coffees on Monzo are two coffees).
DedupeEntry? findDuplicate(
  DedupeEntry incoming,
  Iterable<DedupeEntry> existing, {
  Duration window = defaultDedupeWindow,
  Set<String> alreadyMatchedIds = const {},
}) {
  DedupeEntry? best;
  Duration? bestGap;
  for (final DedupeEntry e in existing) {
    if (e.source == incoming.source) continue;
    if (alreadyMatchedIds.contains(e.id)) continue;
    if (e.pence != incoming.pence) continue;
    final Duration gap = e.time.toUtc().difference(incoming.time.toUtc()).abs();
    if (gap > window) continue;
    if (!merchantsSimilar(e.merchant, incoming.merchant)) continue;
    if (bestGap == null || gap < bestGap) {
      best = e;
      bestGap = gap;
    }
  }
  return best;
}

/// Lower-cases, strips punctuation, card-processor prefixes and
/// location/store-number noise: "SQ *COSTA COFFEE #1234 LONDON" -> "costa coffee".
String normaliseMerchant(String raw) {
  String s = raw.toLowerCase();
  s = s.replaceAll(RegExp(r"^(sq|sumup|zettle|izettle|sp|pp|paypal|tst|ls)\s*\*\s*"), "");
  s = s.replaceAll(RegExp(r"[^a-z0-9 ]"), " ");
  s = s.replaceAll(RegExp(r"\b(ltd|limited|plc|uk|gb|london|store|stores|the)\b"), " ");
  s = s.replaceAll(RegExp(r"\b\d+\b"), " ");
  s = s.replaceAll(RegExp(r"\s+"), " ").trim();
  return s;
}

/// True when either name is empty, one normalised name contains the other,
/// or they share a significant (>= 3 letter) word.
bool merchantsSimilar(String a, String b) {
  final String na = normaliseMerchant(a);
  final String nb = normaliseMerchant(b);
  if (na.isEmpty || nb.isEmpty) return true;
  if (na == nb) return true;
  final String ca = na.replaceAll(" ", "");
  final String cb = nb.replaceAll(" ", "");
  if (ca.contains(cb) || cb.contains(ca)) return true;
  final Set<String> wa = na.split(" ").where((w) => w.length >= 3).toSet();
  final Set<String> wb = nb.split(" ").where((w) => w.length >= 3).toSet();
  return wa.intersection(wb).isNotEmpty;
}
