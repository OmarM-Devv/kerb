// Kerb: non-secret Monzo sync state, kept in KerbStore (SharedPreferences).
//
//   monzo.state    sync bookkeeping (last sync, approval time, wallet pk ...)
//   monzo.imports  Monzo transaction id -> app transaction mapping, with the
//                  category Kerb assigned (for learning from corrections)
//
// No tokens or secrets here (those are in the Keychain, see secret_store.dart).

import 'package:budget/kerb/kerb_store.dart';

class MonzoSyncState {
  MonzoSyncState({
    this.redirectUri,
    this.accountLabel,
    this.accountCreated,
    this.approvedAt,
    this.fullHistoryDone = false,
    this.fullHistoryPartial = false,
    this.lastSyncAt,
    this.lastTransactionAt,
    this.importedCount = 0,
    this.walletPk,
    this.transfersCategoryPk,
    this.categoriesReadAt,
    this.lastError,
    this.unlinkedFrom,
    this.unlinkedUntil,
  });

  static const String storeKey = "monzo.state";

  /// The redirect URI chosen in settings (must match the Monzo portal).
  String? redirectUri;

  /// e.g. "Current account (ending 1234)".
  String? accountLabel;
  DateTime? accountCreated;

  /// When access was approved in the Monzo app (start of the 5-minute
  /// full-history window).
  DateTime? approvedAt;
  bool fullHistoryDone;

  /// True when the 5-minute window was missed, so only ~90 days came in.
  bool fullHistoryPartial;
  DateTime? lastSyncAt;

  /// `created` of the newest Monzo transaction seen.
  DateTime? lastTransactionAt;
  int importedCount;
  String? walletPk;

  /// The "Transfers" category Kerb created for Monzo `transfers`.
  String? transfersCategoryPk;

  /// When this month and last were last read again, to pick up categories he
  /// changed in the Monzo app.
  DateTime? categoriesReadAt;

  /// Short, non-sensitive description of the last failure.
  String? lastError;

  /// A database was restored without the import map that belongs to it.
  /// Payments made between these times may be in the app without a link, out
  /// of date, or missing because he had deleted them.
  DateTime? unlinkedFrom, unlinkedUntil;

  static Future<MonzoSyncState> load(KerbStore store) async {
    final Map<String, dynamic> j = await store.getJson(storeKey) ?? const {};
    return MonzoSyncState(
      redirectUri: j["redirectUri"] as String?,
      accountLabel: j["accountLabel"] as String?,
      accountCreated: _time(j["accountCreated"]),
      approvedAt: _time(j["approvedAt"]),
      fullHistoryDone: j["fullHistoryDone"] == true,
      fullHistoryPartial: j["fullHistoryPartial"] == true,
      lastSyncAt: _time(j["lastSyncAt"]),
      lastTransactionAt: _time(j["lastTransactionAt"]),
      importedCount: (j["importedCount"] as num?)?.toInt() ?? 0,
      walletPk: j["walletPk"] as String?,
      transfersCategoryPk: j["transfersCategoryPk"] as String?,
      categoriesReadAt: _time(j["categoriesReadAt"]),
      lastError: j["lastError"] as String?,
      unlinkedFrom: _time(j["unlinkedFrom"]),
      unlinkedUntil: _time(j["unlinkedUntil"]),
    );
  }

  Future<void> save(KerbStore store) => store.setJson(storeKey, {
        if (redirectUri != null) "redirectUri": redirectUri,
        if (accountLabel != null) "accountLabel": accountLabel,
        if (accountCreated != null)
          "accountCreated": accountCreated!.toUtc().toIso8601String(),
        if (approvedAt != null) "approvedAt": approvedAt!.toUtc().toIso8601String(),
        "fullHistoryDone": fullHistoryDone,
        "fullHistoryPartial": fullHistoryPartial,
        if (lastSyncAt != null) "lastSyncAt": lastSyncAt!.toUtc().toIso8601String(),
        if (lastTransactionAt != null)
          "lastTransactionAt": lastTransactionAt!.toUtc().toIso8601String(),
        "importedCount": importedCount,
        if (walletPk != null) "walletPk": walletPk,
        if (transfersCategoryPk != null)
          "transfersCategoryPk": transfersCategoryPk,
        if (categoriesReadAt != null)
          "categoriesReadAt": categoriesReadAt!.toUtc().toIso8601String(),
        if (lastError != null) "lastError": lastError,
        if (unlinkedFrom != null)
          "unlinkedFrom": unlinkedFrom!.toUtc().toIso8601String(),
        if (unlinkedUntil != null)
          "unlinkedUntil": unlinkedUntil!.toUtc().toIso8601String(),
      });
}

/// One imported (or linked) Monzo transaction.
class MonzoImportRecord {
  MonzoImportRecord({
    required this.pk,
    required this.categoryPk,
    required this.pence,
    required this.created,
    required this.merchant,
    this.sourceCategory,
    this.settled = false,
    this.linkedApplePay = false,
    this.claimedByApplePay = false,
    this.deleted = false,
    this.keepCategory = false,
    this.deletionKnown = false,
    this.typedIn = false,
    this.unsure = false,
    this.verify = false,
    this.filed = false,
    this.chosen = false,
    this.movingTo,
  });

  /// App transactionPk.
  String pk;

  /// Category Kerb assigned (or last learned); compared with the DB to
  /// detect Omar's corrections.
  String categoryPk;
  int pence;
  DateTime created;
  String merchant;
  String? sourceCategory;
  bool settled;

  /// Linked to an Apple Pay transaction that was already in the app.
  bool linkedApplePay;

  /// A late Apple Pay log was matched to this one (monzoAlreadyHasMatch).
  bool claimedByApplePay;

  /// The app transaction was deleted by the user; never re-create it.
  bool deleted;

  /// The user moved it out of the own-accounts category, so sync must
  /// not move it back.
  bool keepCategory;

  /// [deleted] is certain: the app recorded it, or he was asked. Older builds
  /// also set [deleted] on payments a restored backup simply lacked.
  bool deletionKnown;

  /// The row is one he typed in himself, so Kerb never changes it.
  bool typedIn;

  /// Counted as the row it looks like, but he hasn't said it's the same.
  bool unsure;

  /// The row came from an older database: compare it with Monzo once.
  bool verify;

  /// [categoryPk] follows Monzo's own categories. Older builds folded General,
  /// Family and others into Shopping.
  bool filed;

  /// He put this payment in its category himself, so Monzo's doesn't matter.
  bool chosen;

  /// Kerb is moving the row to this category. Saved first, so a move cut
  /// short is finished, not taken for his choice.
  String? movingTo;

  Map<String, dynamic> toJson() => {
        "pk": pk,
        "c": categoryPk,
        "p": pence,
        "t": created.toUtc().toIso8601String(),
        "m": merchant,
        if(sourceCategory!=null) "source":sourceCategory,
        if (settled) "s": 1,
        if (linkedApplePay) "l": 1,
        if (claimedByApplePay) "a": 1,
        if (deleted) "d": 1,
        if (keepCategory) "k": 1,
        if (deletionKnown) "x": 1,
        if (typedIn) "h": 1,
        if (unsure) "u": 1,
        if (verify) "v": 1,
        if (filed) "f": 1,
        if (chosen) "o": 1,
        if (movingTo != null) "to": movingTo,
      };

  static MonzoImportRecord? fromJson(dynamic j) {
    if (j is! Map<String, dynamic>) return null;
    final DateTime? t = _time(j["t"]);
    if (j["pk"] is! String || t == null) return null;
    return MonzoImportRecord(
      pk: j["pk"] as String,
      categoryPk: j["c"] as String? ?? "",
      pence: (j["p"] as num?)?.toInt() ?? 0,
      created: t,
      sourceCategory:j["source"] as String?,
      merchant: j["m"] as String? ?? "",
      settled: j["s"] == 1,
      linkedApplePay: j["l"] == 1,
      claimedByApplePay: j["a"] == 1,
      deleted: j["d"] == 1,
      keepCategory: j["k"] == 1,
      deletionKnown: j["x"] == 1,
      typedIn: j["h"] == 1,
      unsure: j["u"] == 1,
      verify: j["v"] == 1,
      filed: j["f"] == 1,
      chosen: j["o"] == 1,
      movingTo: j["to"] as String?,
    );
  }
}

class MonzoImportMap {
  MonzoImportMap(this.records);

  static const String storeKey = "monzo.imports";

  /// Monzo transaction id -> record.
  final Map<String, MonzoImportRecord> records;

  static Future<MonzoImportMap> load(KerbStore store) async {
    final Map<String, dynamic> j = await store.getJson(storeKey) ?? const {};
    final Map<String, MonzoImportRecord> records = {};
    j.forEach((id, value) {
      final MonzoImportRecord? r = MonzoImportRecord.fromJson(value);
      if (r != null) records[id] = r;
    });
    return MonzoImportMap(records);
  }

  Future<void> save(KerbStore store) => store.setJson(
      storeKey, {for (final e in records.entries) e.key: e.value.toJson()});

  /// App transaction pks already tied to a Monzo transaction.
  Set<String> get linkedPks => {for (final r in records.values) r.pk};
}

DateTime? _time(dynamic v) =>
    v is String ? DateTime.tryParse(v)?.toUtc() : null;
