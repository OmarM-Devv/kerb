// Kerb: which card an Apple Pay tap was made with. iOS only gives a display
// name ("Monzo", "Example Bank Debit"), kept in the transaction's note.
//
// Pure Dart apart from KerbStore, unit-tested directly.

import 'package:budget/kerb/kerb_store.dart';

const String _notePrefix = "Apple Pay";

String applePayNote(String card) =>
    card.isEmpty ? _notePrefix : "$_notePrefix · $card";

/// The card in a note written by [applePayNote], "" if there is none.
String cardFromNote(String note) {
  const String start = "$_notePrefix · ";
  final String line = note.split("\n").first;
  return line.startsWith(start) ? line.substring(start.length).trim() : "";
}

/// Cards treated as Monzo's: any with "Monzo" in the name, plus those he has
/// confirmed in the review list (in case Wallet names the card differently).
class MonzoCards {
  const MonzoCards([this.confirmed = const {}]);

  static const String storeKey = "applePay.monzoCards";

  final Set<String> confirmed;

  static Future<MonzoCards> load(KerbStore store) async {
    final dynamic list = (await store.getJson(storeKey))?["cards"];
    return MonzoCards(
        {if (list is List) ...list.whereType<String>().map(_key)});
  }

  static Future<void> confirm(KerbStore store, String card) async {
    if (_key(card).isEmpty) return;
    final Set<String> all = {...(await load(store)).confirmed, _key(card)};
    await store.setJson(storeKey, {"cards": all.toList()});
  }

  static String _key(String card) => card.trim().toLowerCase();

  /// True for a named card that isn't Monzo's. No name means unknown, which
  /// is treated as Monzo.
  bool isOther(String card) {
    final String key = _key(card);
    return key.isNotEmpty && !key.contains("monzo") && !confirmed.contains(key);
  }
}
