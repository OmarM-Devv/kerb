import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:drift/drift.dart';

const choicesKey = 'review.choices', renewKey = 'review.renew';

/// Use the current ledger for paid status, corrections and deletions.
/// Keep the bank's original local time even for linked Shortcut entries.
Future<List<Entry>> readEntries(DateTime start, DateTime now) async {
  final accounts = {
    for (final w in await database.getAllWallets())
      if ((w.currency ?? 'gbp').toLowerCase() == 'gbp') w.walletPk
  };
  final cats = {
    for (final c in await database.getAllCategories()) c.categoryPk: c.name
  };
  final imports = await MonzoImportMap.load(KerbStore.instance);
  final byPk = {
    for (final r in imports.records.values)
      if (!r.deleted) r.pk: r
  };
  final query = database.select(database.transactions)
    ..where((t) =>
        t.paid.equals(true) &
        t.dateCreated
            .isBiggerOrEqualValue(start.subtract(const Duration(days: 2))) &
        t.dateCreated.isSmallerOrEqualValue(now.add(const Duration(days: 2))));
  final entries = <Entry>[];
  for (final t in await query.get()) {
    if (!accounts.contains(t.walletFk) || kerbTxnFromTransaction(t).isTransfer)
      continue;
    final r = byPk[t.transactionPk];
    final date = r?.created.toLocal() ?? t.dateCreated.toLocal();
    if (date.isBefore(start) || date.isAfter(now)) continue;
    final name = (r?.merchant ?? t.name).trim();
    final category = cats[t.categoryFk] ?? 'Other';
    // By category, so an answer about one untitled payment is only about that
    // kind of spending.
    entries.add(Entry(
        date,
        name.isEmpty ? 'Unnamed ${category.toLowerCase()}' : name,
        category,
        (t.amount * 100).round(),
        source: r?.sourceCategory,
        categoryId: t.categoryFk,
        pk: t.transactionPk));
  }
  return entries..sort((a, b) => b.when.compareTo(a.when));
}
