// Kerb: database-backed KerbTxnSource / KerbCategorySource on Cashew's drift
// database. Only these small queries touch the DB; everything else is pure.

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/widgets/cash_app.dart' show cashAccountPk;
import 'package:budget/struct/databaseGlobal.dart';
import 'package:drift/drift.dart';

/// Cashew's reserved "balance correction" category, also used for transfers
/// between accounts.
const String cashewBalanceCorrectionCategoryPk = "0";

KerbTxn kerbTxnFromTransaction(Transaction t,
        [Set<String>? incomeCategories, String? cashPk]) =>
    KerbTxn(
      id: t.transactionPk,
      amount: t.amount,
      date: t.dateCreated,
      categoryPk: t.categoryFk,
      isTransfer: t.categoryFk == cashewBalanceCorrectionCategoryPk ||
          t.type == TransactionSpecialType.credit ||
          t.type == TransactionSpecialType.debt,
      incomeCategory: incomeCategories?.contains(t.categoryFk),
      name: t.name,
      isCash: cashPk != null && t.walletFk == cashPk,
    );

Future<Set<String>> _incomeCategoryPks() async => {
      for (final TransactionCategory c in await database.getAllCategories())
        if (c.income) c.categoryPk
    };

class DbKerbSources implements KerbTxnSource, KerbCategorySource {
  const DbKerbSources();

  SimpleSelectStatement<$TransactionsTable, Transaction> _query(
          DateRange range) =>
      database.select(database.transactions)
        ..where((t) =>
            t.dateCreated.isBiggerOrEqualValue(range.start) &
            t.dateCreated.isSmallerThanValue(range.end) &
            t.paid.equals(true));

  @override
  Future<List<KerbTxn>> getRange(DateRange range) async {
    final Set<String> income = await _incomeCategoryPks();
    final String? cash = await cashAccountPk();
    return (await _query(range).get())
        .map((t) => kerbTxnFromTransaction(t, income, cash))
        .toList();
  }

  @override
  Stream<List<KerbTxn>> watchRange(DateRange range) =>
      _query(range).watch().asyncMap((rows) async {
        final Set<String> income = await _incomeCategoryPks();
        final String? cash = await cashAccountPk();
        return rows
            .map((t) => kerbTxnFromTransaction(t, income, cash))
            .toList();
      });

  @override
  Stream<void> changes() => database
      .tableUpdates(TableUpdateQuery.onTable(database.transactions))
      .map((_) {});

  SimpleSelectStatement<$CategoriesTable, TransactionCategory>
      _categoriesQuery() => database.select(database.categories)
        ..where((c) =>
            c.mainCategoryPk.isNull() &
            c.income.equals(false) &
            c.categoryPk.equals(cashewBalanceCorrectionCategoryPk).not())
        ..orderBy([(c) => OrderingTerm.asc(c.order)]);

  static CategoryInfo _info(TransactionCategory c) => CategoryInfo(
      pk: c.categoryPk, name: c.name, colourHex: c.colour, order: c.order);

  @override
  Future<List<CategoryInfo>> getExpenseCategories() async =>
      (await _categoriesQuery().get()).map(_info).toList();

  @override
  Stream<List<CategoryInfo>> watchExpenseCategories() =>
      _categoriesQuery().watch().map((rows) => rows.map(_info).toList());
}
