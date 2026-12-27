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
// [fitTap] is the fuller rule for an Apple Pay tap against a Monzo payment. It
// also says when a match could be wrong, so callers can flag it for review.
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

/// Monzo's `created` is normally a few seconds from the tap.
const Duration instantWindow = Duration(seconds: 15);
const Duration sameTapWindow = Duration(minutes: 2);

/// Beyond this, "same amount but no merchant" may well be another payment.
const Duration blankMerchantCertainWindow = Duration(minutes: 10);

/// How well two records fit: the lowest [rank] is best. [unsure] means they
/// could be different payments, so counting them once must be flagged.
typedef Fit = ({int rank, bool unsure});

/// Whether an Apple Pay tap and a Monzo payment are the same purchase, or null
/// if not. [otherCard]: Wallet's name for the card doesn't mention Monzo. That
/// may only be how the card is named, so a near match still counts once, but
/// is always flagged.
Fit? fitTap({
  required bool sameAmount,
  required String tapMerchant,
  required String paymentMerchant,
  required Duration gap,
  required bool otherCard,
}) {
  final bool blank = normaliseMerchant(tapMerchant).isEmpty ||
      normaliseMerchant(paymentMerchant).isEmpty;
  final bool similar =
      !blank && merchantsSimilar(tapMerchant, paymentMerchant);
  if (otherCard) {
    if (!sameAmount) return null;
    if (gap <= sameTapWindow) return (rank: similar ? 4 : 5, unsure: true);
    return similar && gap <= blankMerchantCertainWindow
        ? (rank: 6, unsure: true)
        : null;
  }
  if (!sameAmount) {
    // Changed in the app, or settled at another amount (fuel, hotels).
    if (similar && gap <= sameTapWindow) return (rank: 7, unsure: false);
    return gap <= instantWindow ? (rank: 8, unsure: true) : null;
  }
  if (gap <= instantWindow || similar && gap <= sameTapWindow) {
    return (rank: 2, unsure: false);
  }
  if (gap <= sameTapWindow) return (rank: 3, unsure: !blank);
  if (gap > defaultDedupeWindow) return null;
  if (similar) return (rank: 5, unsure: false);
  return blank
      ? (rank: 9, unsure: gap > blankMerchantCertainWindow)
      : null;
}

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
  // Older builds of the Shortcuts action sent this when iOS gave no merchant.
  return s == "unknown merchant" ? "" : s;
}

/// Words that say nothing about which shop it is.
const Set<String> _filler = {
  "and", "for", "from", "with", "you", "your", "com", "www", "net", "org",
};

/// True when either name is empty, one normalised name contains the other,
/// or they share a significant (>= 3 letter) word. Names of one or two
/// letters must appear as a word: "EE" is not in "coffee".
bool merchantsSimilar(String a, String b) {
  final String na = normaliseMerchant(a);
  final String nb = normaliseMerchant(b);
  if (na.isEmpty || nb.isEmpty) return true;
  if (na == nb) return true;
  final String ca = na.replaceAll(" ", "");
  final String cb = nb.replaceAll(" ", "");
  if (ca == cb) return true;
  if (ca.length < 3 || cb.length < 3) {
    return " $na ".contains(" $nb ") || " $nb ".contains(" $na ");
  }
  if (ca.contains(cb) || cb.contains(ca)) return true;
  Set<String> words(String s) => {
        for (final String w in s.split(" "))
          if (w.length >= 3 && !_filler.contains(w)) w
      };
  return words(na).intersection(words(nb)).isNotEmpty;
}
