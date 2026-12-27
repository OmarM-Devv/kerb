// Kerb: MonzoLedger backed by Cashew's drift database (global `database`).
// Writes go to the local app database only; nothing here talks to Monzo.

import 'dart:convert';

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/categorise/monzo_categories.dart';
import 'package:budget/kerb/monzo/monzo_ledger.dart';
import 'package:budget/kerb/shortcuts/apple_pay_card.dart';
import 'package:budget/kerb/widgets/cash_app.dart' show cashAccountPk;
import 'package:budget/pages/addWalletPage.dart'
    show initializeBalanceCorrectionCategory;
import 'package:budget/struct/databaseGlobal.dart';
import 'package:drift/drift.dart';

class CashewMonzoLedger implements MonzoLedger {
  const CashewMonzoLedger();

  static const String walletName = "Monzo";

  @override
  Future<String> ensureMonzoWallet({String? knownWalletPk}) async {
    if (knownWalletPk != null) {
      final TransactionWallet? known =
          await database.getWalletInstanceOrNull(knownWalletPk);
      if (known != null) return known.walletPk;
    }
    final List<TransactionWallet> wallets = await database.getAllWallets();
    for (final TransactionWallet w in wallets) {
      if (w.name.trim().toLowerCase() == walletName.toLowerCase() &&
          (w.currency == null || w.currency == "gbp")) {
        return w.walletPk;
      }
    }
    return createGbpWallet(walletName);
  }

  static Future<String> createGbpWallet(String name) async {
    final int count = (await database.getTotalCountOfWallets()).first ?? 0;
    final int rowId = await database.createOrUpdateWallet(
      TransactionWallet(
        walletPk: "-1",
        name: name,
        colour: null,
        dateCreated: DateTime.now(),
        dateTimeModified: null,
        order: count,
        currency: "gbp",
        decimals: 2,
        homePageWidgetDisplay: defaultWalletHomePageWidgetDisplay,
      ),
      insert: true,
    );
    return (await database.getWalletFromRowId(rowId)).walletPk;
  }

  @override
  Future<List<LedgerCategory>> mainCategories() async {
    final List<TransactionCategory> all = await database.getAllCategories();
    return all
        .map((c) =>
            LedgerCategory(pk: c.categoryPk, income: c.income, name: c.name))
        .toList();
  }

  @override
  Future<void> createCategory(MonzoCategory c) async {
    final int count = (await database.getTotalCountOfCategories()).first ?? 0;
    await database.createOrUpdateCategory(
      TransactionCategory(
        categoryPk: c.pk,
        name: c.name,
        colour: c.colour,
        iconName: c.icon,
        dateCreated: DateTime.now(),
        dateTimeModified: null,
        order: count,
        income: c.income,
      ),
      updateSharedEntry: false,
    );
  }

  @override
  Future<void> renameCategory(String pk, String from, String to) =>
      (database.update(database.categories)
            ..where((c) => c.categoryPk.equals(pk) & c.name.equals(from)))
          .write(CategoriesCompanion(name: Value(to)));

  @override
  Future<bool> categoryDeleted(String pk) async =>
      (await database.getAllDeleteLogs()).any((l) =>
          l.type == DeleteLogType.TransactionCategory && l.entryPk == pk);

  @override
  Future<Set<String>> budgetedCategories() async => {
        for (final Budget b in await database.getAllBudgets())
          ...?b.categoryFks,
      };

  @override
  Future<Set<String>> refile(Map<String, ({String from, String to})> moves) =>
      database.transaction(() async {
        final Set<String> done = {};
        for (final MapEntry<String, ({String from, String to})> e
            in moves.entries) {
          final int changed = await (database.update(database.transactions)
                ..where((t) =>
                    t.transactionPk.equals(e.key) &
                    t.categoryFk.equals(e.value.from) &
                    t.subCategoryFk.isNull()))
              .write(TransactionsCompanion(categoryFk: Value(e.value.to)));
          if (changed > 0 ||
              (await database.tryGetTransactionFromPk(e.key))?.categoryFk ==
                  e.value.to) done.add(e.key);
        }
        return done;
      });

  @override
  Future<String> ensureOwnTransferCategory() async =>
      (await initializeBalanceCorrectionCategory()).categoryPk;

  @override
  Future<bool> setCategory(String pk, String categoryPk) async {
    final Transaction? t = await database.tryGetTransactionFromPk(pk);
    if (t == null) return false;
    if (t.categoryFk == categoryPk) return true;
    await database.createOrUpdateTransaction(
      t.copyWith(categoryFk: categoryPk),
      originalTransaction: t,
      updateSharedEntry: false,
    );
    return true;
  }

  @override
  Future<String> insertTransaction({
    required String name,
    required double amount,
    required DateTime date,
    required String categoryPk,
    required String walletPk,
  }) async {
    final int? rowId = await database.createOrUpdateTransaction(
      Transaction(
        transactionPk: "-1",
        name: name,
        amount: amount,
        note: "",
        categoryFk: categoryPk,
        walletFk: walletPk,
        dateCreated: date,
        income: amount > 0,
        paid: true,
        skipPaid: false,
        methodAdded: MethodAdded.monzo,
      ),
      insert: true,
      updateSharedEntry: false,
    );
    if (rowId == null) throw StateError("Kerb: transaction insert failed");
    return (await database.getTransactionFromRowId(rowId)).transactionPk;
  }

  @override
  Future<bool> updateAmount(String pk, double amount) async {
    final Transaction? t = await database.tryGetTransactionFromPk(pk);
    if (t == null) return false;
    await database.createOrUpdateTransaction(
      t.copyWith(amount: amount, income: amount > 0),
      originalTransaction: t,
      updateSharedEntry: false,
    );
    return true;
  }

  @override
  Future<bool> moveToWallet(String pk, String walletPk) async {
    final Transaction? t = await database.tryGetTransactionFromPk(pk);
    if (t == null) return false;
    if (t.walletFk == walletPk) return true;
    await database.createOrUpdateTransaction(
      t.copyWith(walletFk: walletPk),
      originalTransaction: t,
      updateSharedEntry: false,
    );
    return true;
  }

  @override
  Future<List<LedgerTransaction>> rowsBetween(
      DateTime start, DateTime end) async {
    // Cash is never a card payment, whatever the amount.
    final String? cash = await cashAccountPk();
    final Set<String> pounds = {
      for (final TransactionWallet w in await database.getAllWallets())
        if ((w.currency ?? "gbp") == "gbp" && w.walletPk != cash) w.walletPk
    };
    final List<Transaction> rows = await (database.select(database.transactions)
          ..where((t) =>
              t.dateCreated.isBetweenValues(start.toLocal(), end.toLocal())))
        .get();
    return [
      for (final Transaction t in rows)
        if (_kind(t) != RowKind.manual ||
            // Not planned payments, loans, corrections or other currencies.
            (t.paid &&
                t.type != TransactionSpecialType.credit &&
                t.type != TransactionSpecialType.debt &&
                t.categoryFk != "0" &&
                t.methodAdded != MethodAdded.preview &&
                pounds.contains(t.walletFk)))
          _toLedger(t)
    ];
  }

  @override
  Future<void> relabel(String pk, String name, DateTime date) async {
    final Transaction? t = await database.tryGetTransactionFromPk(pk);
    if (t == null) return;
    await database.createOrUpdateTransaction(
      t.copyWith(name: name, dateCreated: date),
      originalTransaction: t,
      updateSharedEntry: false,
    );
  }

  @override
  Future<DateTime?> firstImportDate() async =>
      (await (database.select(database.transactions)
                ..where((t) => t.methodAdded.equalsValue(MethodAdded.monzo))
                ..orderBy([(t) => OrderingTerm.asc(t.dateCreated)])
                ..limit(1))
              .getSingleOrNull())
          ?.dateCreated;

  @override
  Future<LedgerTransaction?> find(String pk) async {
    final Transaction? t = await database.tryGetTransactionFromPk(pk);
    return t == null ? null : _toLedger(t);
  }

  /// Cashew's own list of the last 50 deletions. It's kept outside the
  /// database, so unlike the log it survives restoring an older backup.
  static Set<String> _recentlyDeleted() {
    try {
      final dynamic list = jsonDecode(
          sharedPreferences.getString("recentlyDeletedTransactions") ?? "[]");
      return {for (final dynamic e in list as List) "${(e as Map)["key"]}"};
    } catch (_) {
      return {};
    }
  }

  static Future<List<DeleteLog>> _deletions() async => [
        for (final DeleteLog log in await database.getAllDeleteLogs())
          if (log.type == DeleteLogType.Transaction) log
      ];

  @override
  Future<Set<String>> deletedInApp(Iterable<String> pks) async => {
        ..._recentlyDeleted(),
        for (final DeleteLog log in await _deletions()) log.entryPk
      }.intersection(pks.toSet());

  @override
  Future<bool> deletionsForgotten() async => _recentlyDeleted().length >= 50;

  @override
  Future<DateTime?> lastDeletionExcept(Set<String> known) async {
    final List<DateTime> times = [
      for (final DeleteLog log in await _deletions())
        if (!known.contains(log.entryPk)) log.dateTimeModified
    ]..sort();
    return times.lastOrNull;
  }

  @override
  Future<Map<String, String>> currentCategories(Iterable<String> pks) async {
    final List<String> all = pks.toList();
    final Map<String, String> result = {};
    // Stay well under SQLite's bound-variable limit.
    for (int i = 0; i < all.length; i += 500) {
      final List<String> chunk =
          all.sublist(i, i + 500 > all.length ? all.length : i + 500);
      final List<Transaction> rows = await database.getTransactionsFromPk(chunk);
      for (final Transaction t in rows) {
        result[t.transactionPk] = t.categoryFk;
      }
    }
    return result;
  }

  static RowKind _kind(Transaction t) => switch (t.methodAdded) {
        MethodAdded.monzo => RowKind.monzo,
        MethodAdded.applePay => RowKind.applePay,
        _ => RowKind.manual,
      };

  static LedgerTransaction _toLedger(Transaction t) => LedgerTransaction(
        pk: t.transactionPk,
        name: t.name,
        amount: t.amount,
        date: t.dateCreated,
        categoryPk: t.categoryFk,
        walletPk: t.walletFk,
        card: cardFromNote(t.note),
        kind: _kind(t),
        modified: t.dateTimeModified,
      );
}
