// Kerb: saves the cash he tapped into the QuickAdd widget, and keeps cash
// machine withdrawals in step with it (see cash.dart).
//
// A payment's transactionPk comes from the widget's own id for it, so if Kerb
// is closed at any point the next run finds the one already saved.

import 'dart:convert';

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/cashew_monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_dedupe.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/shortcuts/apple_pay_logger.dart'
    show defaultExpenseCategoryPk;
import 'package:budget/kerb/widgets/cash.dart';
import 'package:budget/kerb/widgets/quick_categories.dart';
import 'package:budget/kerb/widgets/widget_channel.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

const String cashAccountName = 'Cash';

/// {"wallet": pk, "since": date, "set": {withdrawal pk: [pence, ...]}}
const String cashKey = 'widgets.cash';

/// The most one cash payment can be: £10,000.
const int maxQuickPence = 1000000;

const CashewMonzoLedger _ledger = CashewMonzoLedger();

/// His Cash account, or null if there isn't one. Monzo payments are never
/// matched with what's in it.
Future<String?> cashAccountPk([KerbStore? store]) async {
  final dynamic known =
      (await (store ?? KerbStore.instance).getJson(cashKey))?['wallet'];
  String? named;
  for (final TransactionWallet w in await database.getAllWallets()) {
    if ((w.currency ?? 'gbp').toLowerCase() != 'gbp') continue;
    if (w.walletPk == known) return w.walletPk;
    if (w.name.trim().toLowerCase() == cashAccountName.toLowerCase()) {
      named ??= w.walletPk;
    }
  }
  return named;
}

class QuickAdd {
  const QuickAdd(this.id, this.pence, this.categoryPk, this.at);
  final String id;
  final int pence;
  final String categoryPk;
  final DateTime at;

  String get transactionPk => 'cash-$id';

  /// The id, and the payment unless it can't be one. Null: not even an id.
  static ({String id, QuickAdd? add})? read(String raw, DateTime now) {
    dynamic j;
    try {
      j = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (j is! Map || j['id'] is! String || (j['id'] as String).isEmpty) {
      return null;
    }
    final String id = j['id'];
    final dynamic pence = j['amount'];
    if (j['type'] != 'spend' ||
        pence is! int ||
        pence <= 0 ||
        pence > maxQuickPence) return (id: id, add: null);
    final DateTime at =
        DateTime.tryParse('${j['at']}')?.toLocal() ?? now;
    return (
      id: id,
      add: QuickAdd(
          id, pence, '${j['categoryPk']}', at.isAfter(now) ? now : at)
    );
  }
}

/// Saves everything waiting on the widgets. Returns how many were added.
/// [tell] is given a sentence when one had to go in another category.
Future<int> drainQuickAdds(
    {void Function(String title, String text)? tell,
    DateTime Function() clock = DateTime.now}) async {
  final KerbStore store = KerbStore.instance;
  // The database is about to be replaced: keep them for the new one.
  if (await kerbRestorePending(store)) return 0;
  final List<String> waiting = await pendingQuickAdds();
  if (waiting.isEmpty) return 0;
  int added = 0;
  // The same lock as Monzo sync, so neither misses what the other is adding.
  await withMonzoImportsLock(() async {
    for (final String raw in waiting) {
      final read = QuickAdd.read(raw, clock());
      if (read == null) continue;
      try {
        if (read.add != null) {
          final bool? saved = await _save(read.add!, store, tell);
          if (saved == null) continue;
          if (saved) added++;
        }
        await clearQuickAdd(read.id);
      } catch (e) {
        // It stays on the widget and is tried again next time.
        debugPrint('Kerb widgets: cash not saved: ${e.runtimeType}');
      }
    }
    if (added > 0) await _settle(store);
  });
  return added;
}

/// True when added now, false when it already was, null when it can't be yet.
Future<bool?> _save(QuickAdd a, KerbStore store,
    void Function(String title, String text)? tell) async {
  if (await database.tryGetTransactionFromPk(a.transactionPk) != null ||
      // Saved last time, and he has deleted it since.
      (await _ledger.deletedInApp([a.transactionPk])).isNotEmpty) return false;
  final CategoryInfo? category = await _category(a.categoryPk);
  if (category == null) return null;
  await database.createOrUpdateTransaction(Transaction(
    transactionPk: a.transactionPk,
    name: cashTitle(category),
    amount: -a.pence / 100,
    note: '',
    categoryFk: category.pk,
    walletFk: await _ensureCashAccount(store),
    dateCreated: a.at,
    income: false,
    paid: true,
    skipPaid: false,
  ));
  if (category.pk != a.categoryPk &&
      await database.getCategoryInstanceOrNull(a.categoryPk) == null) {
    tell?.call('${formatGbp(a.pence / 100)} cash is in ${category.name}',
        'The category you picked has been deleted.');
  }
  return true;
}

/// The one he picked, its main category if it has become a subcategory, or
/// where Kerb puts anything it can't place.
Future<CategoryInfo?> _category(String pk) async {
  final String? main =
      (await database.getCategoryInstanceOrNull(pk))?.mainCategoryPk;
  final List<CategoryInfo> all =
      await const DbKerbSources().getExpenseCategories();
  CategoryInfo? find(String? pk) => all.where((c) => c.pk == pk).firstOrNull;
  return find(main ?? pk) ?? find(defaultExpenseCategoryPk(all));
}

Future<String> _ensureCashAccount(KerbStore store) async {
  final String pk = await cashAccountPk(store) ??
      await CashewMonzoLedger.createGbpWallet(cashAccountName);
  final Map<String, dynamic> state = await store.getJson(cashKey) ?? {};
  if (state['wallet'] != pk || state['since'] == null) {
    await store.setJson(cashKey, {
      ...state,
      'wallet': pk,
      // Cash he kept track of here before now stays as he left it.
      'since': state['since'] ?? DateTime.now().toUtc().toIso8601String(),
    });
  }
  return pk;
}

/// Takes logged cash off the withdrawals it came from. Safe to run at any
/// time, any number of times. Returns the cash he has taken out and not
/// logged, in pence.
Future<int> settleCash([DateTime? now]) async {
  final KerbStore store = KerbStore.instance;
  if (await kerbRestorePending(store)) return 0;
  return withMonzoImportsLock(() => _settle(store, now));
}

Future<int> _settle(KerbStore store, [DateTime? now]) async {
  final CashPlan plan = await _plan(store);
  if (plan.changes.isNotEmpty) await _apply(store, plan.changes);
  return plan.inHand(now ?? DateTime.now());
}

Future<void> _apply(KerbStore store, Map<String, int> changes) async {
  final Map<String, dynamic> state = await store.getJson(cashKey) ?? {};
  final dynamic old = state['set'];
  final Map<String, Transaction> rows = {
    for (final Transaction t
        in await database.getTransactionsFromPk(changes.keys.toList()))
      t.transactionPk: t
  };
  // Both amounts are noted first, so whichever one is there if Kerb closes
  // halfway is known to be Kerb's own and not a change he made.
  await store.setJson(cashKey, {
    ...state,
    'set': {
      if (old is Map) ...old,
      for (final MapEntry<String, int> e in changes.entries)
        if (rows[e.key] case final Transaction t)
          e.key: [-(t.amount * 100).round(), e.value],
    }
  });
  for (final MapEntry<String, int> e in changes.entries) {
    await _ledger.updateAmount(e.key, e.value == 0 ? 0 : -e.value / 100);
  }
}

Future<CashPlan> _plan(KerbStore store) async {
  final Map<String, dynamic> state = await store.getJson(cashKey) ?? {};
  final String? account = await cashAccountPk(store);
  final DateTime? since = DateTime.tryParse('${state['since']}')?.toLocal();
  final List<MapEntry<String, MonzoImportRecord>> records = [
    for (final r in (await MonzoImportMap.load(store)).records.entries)
      if (r.value.sourceCategory == 'cash' &&
          r.value.pence < 0 &&
          !r.value.typedIn &&
          !r.value.unsure)
        r
  ];
  if (records.isEmpty) return CashPlan(const [], const []);

  final List<Transaction> cash = account == null || since == null
      ? const []
      : await (database.select(database.transactions)
            ..where((t) =>
                t.walletFk.equals(account) &
                t.paid.equals(true) &
                t.amount.isSmallerThanValue(0) &
                (t.dateCreated.isBiggerOrEqualValue(since) |
                    t.transactionPk.like('cash-%'))))
          .get();
  final Map<String, Transaction> rows = {
    for (final Transaction t in await database.getTransactionsFromPk(
        [for (final r in records) r.value.pk]))
      t.transactionPk: t
  };
  final dynamic set = state['set'];
  Withdrawal withdrawal(MonzoImportRecord r) {
    final Transaction? t = rows[r.pk];
    final bool counts = t != null && !kerbTxnFromTransaction(t).isTransfer;
    final int counted = counts ? -(t.amount * 100).round() : 0;
    final dynamic mine = set is Map ? set[r.pk] : null;
    return Withdrawal(
        pk: r.pk,
        when: r.created.toLocal(),
        pence: -r.pence,
        counted: counted,
        ours: counts &&
            (counted == -r.pence || (mine is List && mine.contains(counted))));
  }

  return CashPlan([
    for (final r in records) withdrawal(r.value)
  ], [
    for (final Transaction t in cash)
      if (!kerbTxnFromTransaction(t).isTransfer)
        CashSpend(t.dateCreated.toLocal(), -(t.amount * 100).round())
  ]);
}
