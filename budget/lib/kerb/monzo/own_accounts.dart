// Kerb: money moved to his own accounts at other banks (another current
// account, a savings account, a crypto exchange top-up) is not spending.
//
// Monzo can't tell these apart from paying someone else, so Kerb recognises
// them two ways:
//   1. the payee name is the account holder's own name (Monzo shows a
//      transfer to your own account elsewhere under your own name);
//   2. the payee is on the list he keeps in Settings > Kerb > Monzo sync.
// Matching transactions go to Cashew's balance-correction category, which
// the payday budget, caps, savings plan and year review already ignore.
//
// Pure Dart apart from KerbStore.

import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/kerb_store.dart';

class OwnAccounts {
  const OwnAccounts({this.payees = const [], this.ownerNames = const []});

  static const String storeKey = "monzo.ownPayees";

  /// Payee names he listed, as typed.
  final List<String> payees;

  /// The Monzo account holder's name(s), from /accounts.
  final List<String> ownerNames;

  static Future<List<String>> loadPayees(KerbStore store) async {
    final Map<String, dynamic>? j = await store.getJson(storeKey);
    final dynamic list = j?["payees"];
    return list is List ? list.whereType<String>().toList() : const [];
  }

  /// One payee per line or comma. Blank and duplicate entries are dropped.
  static List<String> parse(String text) {
    final Set<String> seen = {};
    return [
      for (final String raw in text.split(RegExp(r"[\n,]")))
        if (raw.trim().isNotEmpty && seen.add(normaliseMerchant(raw))) raw.trim()
    ];
  }

  static Future<void> savePayees(KerbStore store, List<String> payees) =>
      store.setJson(storeKey, {"payees": payees});

  /// True when a transaction titled [name] is a move to or from one of his
  /// own accounts. [isTransfer] limits the own-name check to transfers, so a
  /// shop that happens to share his name is never caught.
  bool matches(String name, {required bool isTransfer}) {
    final String n = normaliseMerchant(name);
    if (n.isEmpty) return false;
    for (final String p in payees) {
      final String q = normaliseMerchant(p);
      if (q.length >= 3 && (" $n ").contains(" $q ")) return true;
    }
    if (!isTransfer) return false;
    final Set<String> words = n.split(" ").toSet();
    for (final String owner in ownerNames) {
      final List<String> parts = normaliseMerchant(owner)
          .split(" ")
          .where((w) => w.length >= 2)
          .toList();
      // First and last name at least, so a sibling with the same surname
      // doesn't match.
      if (parts.length >= 2 && parts.every(words.contains)) return true;
    }
    return false;
  }
}
