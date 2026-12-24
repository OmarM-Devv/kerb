// Kerb: MonzoLedger backed by Cashew's drift database (global `database`).
// Writes go to the local app database only; nothing here talks to Monzo.

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/monzo/monzo_ledger.dart';
import 'package:budget/kerb/shortcuts/apple_pay_card.dart';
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
        .map((c) => LedgerCategory(pk: c.categoryPk, income: c.income))
        .toList();
  }

  @override
  Future<String> ensureExpenseCategory(String name, String iconName,
      {String? knownPk}) async {
    final List<TransactionCategory> all = await database.getAllCategories();
    if (knownPk != null) {
      for (final TransactionCategory c in all) {
        if (c.categoryPk == knownPk) return knownPk;
      }
    }
    for (final TransactionCategory c in all) {
      if (!c.income && c.name.trim().toLowerCase() == name.toLowerCase()) {
        return c.categoryPk;
      }
    }
    final int count = (await database.getTotalCountOfCategories()).first ?? 0;
    final int rowId = await database.createOrUpdateCategory(
      TransactionCategory(
        categoryPk: "-1",
        name: name,
        colour: null,
        iconName: iconName,
        dateCreated: DateTime.now(),
        dateTimeModified: null,
        order: count,
        income: false,
      ),
      insert: true,
      updateSharedEntry: false,
    );
    return (await database.getCategoryFromRowId(rowId)).categoryPk;
  }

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
  Future<List<LedgerTransaction>> applePayTransactionsBetween(
          DateTime start, DateTime end) =>
      _addedBy(MethodAdded.applePay, start, end);

  @override
  Future<List<LedgerTransaction>> monzoTransactionsBetween(
          DateTime start, DateTime end) =>
      _addedBy(MethodAdded.monzo, start, end);

  static Future<List<LedgerTransaction>> _addedBy(
      MethodAdded method, DateTime start, DateTime end) async {
    final List<Transaction> rows = await (database.select(database.transactions)
          ..where((t) =>
              t.methodAdded.equalsValue(method) &
              t.dateCreated.isBetweenValues(start.toLocal(), end.toLocal())))
        .get();
    return rows.map(_toLedger).toList();
  }

  @override
  Future<LedgerTransaction?> find(String pk) async {
    final Transaction? t = await database.tryGetTransactionFromPk(pk);
    return t == null ? null : _toLedger(t);
  }

  @override
  Future<Set<String>> deletedInApp(Iterable<String> pks) async {
    final Set<String> wanted = pks.toSet();
    return {
      for (final DeleteLog log in await database.getAllDeleteLogs())
        if (log.type == DeleteLogType.Transaction &&
            wanted.contains(log.entryPk))
          log.entryPk
    };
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

  static LedgerTransaction _toLedger(Transaction t) => LedgerTransaction(
        pk: t.transactionPk,
        name: t.name,
        amount: t.amount,
        date: t.dateCreated,
        categoryPk: t.categoryFk,
        walletPk: t.walletFk,
        card: cardFromNote(t.note),
      );
}
