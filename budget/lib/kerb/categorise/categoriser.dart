// Kerb: categorisation shared by Monzo sync and Apple Pay auto-log.
//
// Order of precedence when picking a category for a merchant:
//   1. what Omar taught it (a correction he made to a previous transaction
//      from the same merchant), stored per normalised merchant name;
//   2. Monzo's own category for the transaction (monzo_categories.dart);
//   3. nothing (caller falls back to its default / asks).
//
// Pure Dart apart from KerbStore, so it is unit-tested with InMemoryKerbStore.

import 'package:budget/kerb/categorise/monzo_categories.dart';
import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/kerb_store.dart';

/// Cashew's default category primary keys, by the names Cashew gave them. See
/// [MonzoCategoryPk] for all of them by the names he sees.
class CashewDefaultCategory {
  static const String dining = "1";
  static const String groceries = "2";
  static const String shopping = "3";
  static const String transit = "4";
  static const String entertainment = "5";
  static const String billsFees = "6";
  static const String gifts = "7";
  static const String beauty = "8";
  static const String work = "9";
  static const String travel = "10";
  static const String income = "11";
}

/// Monzo category (transaction.category) -> Kerb's categoryPk. Null for
/// transfers and savings, so the caller can decide.
final Map<String, String?> monzoCategoryToCashew = {
  for (final MonzoCategory c in monzoCategories)
    c.code: c.code == "transfers" || c.code == "savings" ? null : c.pk
};

class MerchantCategoriser {
  MerchantCategoriser([KerbStore? store]) : _store = store;

  final KerbStore? _store;
  KerbStore get store => _store ?? KerbStore.instance;

  static const String storeKey = "merchantCategories";

  static String keyFor(String merchant) => normaliseMerchant(merchant);

  Future<Map<String, dynamic>> _all() async =>
      await store.getJson(storeKey) ?? <String, dynamic>{};

  /// Remember that [merchant] belongs in [categoryPk]. Called when Omar
  /// re-categorises a transaction, so later ones from the same merchant
  /// follow his choice.
  Future<void> learn(String merchant, String categoryPk) async {
    final String key = keyFor(merchant);
    if (key.isEmpty) return;
    final Map<String, dynamic> all = await _all();
    all[key] = categoryPk;
    await store.setJson(storeKey, all);
  }

  Future<void> forget(String merchant) async {
    final Map<String, dynamic> all = await _all();
    all.remove(keyFor(merchant));
    await store.setJson(storeKey, all);
  }

  Future<String?> learnedCategoryPk(String merchant) async {
    final String key = keyFor(merchant);
    if (key.isEmpty) return null;
    final dynamic value = (await _all())[key];
    return value is String ? value : null;
  }

  /// Best category pk for a transaction, or null if there is no opinion.
  /// [existingCategoryPks], when given, filters out categories Omar deleted.
  Future<String?> suggest({
    required String merchant,
    String? monzoCategory,
    Set<String>? existingCategoryPks,
  }) async {
    bool ok(String? pk) =>
        pk != null &&
        (existingCategoryPks == null || existingCategoryPks.contains(pk));
    final String? learned = await learnedCategoryPk(merchant);
    if (ok(learned)) return learned;
    final String? mapped =
        monzoCategory == null ? null : monzoCategoryToCashew[monzoCategory];
    if (ok(mapped)) return mapped;
    return null;
  }
}
