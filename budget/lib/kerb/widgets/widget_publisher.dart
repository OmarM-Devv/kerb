// Kerb: keeps the iPhone widgets up to date. FoodMonitor and SavingsMonitor
// already recalculate after every edit, import, sync, settings change and
// midnight, so this listens to them and needs no calls from anywhere else.
//
// Nothing here may slow the app down or throw into it: it waits for things to
// settle, works the figures out in another isolate, and only on an iPhone.

import 'dart:async';
import 'dart:convert';

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/emergency/emergency.dart';
import 'package:budget/kerb/food/food_app.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/review/data.dart';
import 'package:budget/kerb/savings/saved_moves.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/savings/savings_math.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/kerb/task_lock.dart';
import 'package:budget/kerb/widgets/cash_app.dart';
import 'package:budget/kerb/widgets/quick_categories.dart';
import 'package:budget/kerb/widgets/snapshot.dart';
import 'package:budget/kerb/widgets/widget_channel.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

final WidgetPublisher widgetPublisher = WidgetPublisher();

class WidgetPublisher {
  static const Duration _settle = Duration(seconds: 1);

  Timer? _debounce;
  bool _started = false;
  final TaskLock _lock = TaskLock();

  /// Figures that have changed and not been sent yet.
  bool get waiting => _debounce != null;

  void start() {
    if (_started || kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    _started = true;
    savings.addListener(changed);
    foodState.addListener(changed);
    // Categories on the QuickAdd widget can be renamed or deleted.
    database
        .tableUpdates(TableUpdateQuery.onTable(database.categories))
        .listen((_) => changed());
    changed();
  }

  void changed() {
    _debounce?.cancel();
    _debounce = Timer(_settle, publish);
  }

  /// Sends what's waiting now, as Kerb is about to be suspended.
  Future<void> flush() async {
    if (waiting) await publish();
  }

  Future<void> publish() {
    _debounce?.cancel();
    _debounce = null;
    return _lock.run(() async {
      try {
        // Until the savings plan is worked out there is no safe to spend.
        if (!savings.loaded) return;
        final Map<String, dynamic> snapshot = await compute(
            buildWidgetSnapshot, await loadWidgetInputs(DateTime.now()));
        await saveWidgets(jsonEncode(snapshot));
      } catch (e) {
        debugPrint('Kerb widgets: not updated: ${e.runtimeType}');
      }
    });
  }
}

/// Everything the snapshot is worked out from.
Future<WidgetInputs> loadWidgetInputs(DateTime now) async {
  final KerbStore store = KerbStore.instance;
  // First, so the figures below have it.
  final int cashOut = await settleCash(now);
  final DateTime started =
      DateTime.tryParse(await store.getString('started') ?? '') ?? now;
  final PaydaySettings? payday = await PaydayStore(store).load();
  final List<CategoryCap> caps = await CapsStore(store).loadCaps();
  final List<Bill> bills = await BillsStore(store).loadTracked(now);
  final FundProgress? fund = savings.fund;
  final GoalProgress goal = savings.goal;
  return WidgetInputs(
    now: now,
    started: started,
    payday: payday,
    txns: await const DbKerbSources()
        .getRange(widgetTxnRange(payday, caps, bills, now)),
    entries:
        await readEntries(DateTime(started.year, started.month - 12), now),
    bills: bills,
    caps: caps,
    targets: Targets.fromJson(await store.getJson(Targets.key)),
    choices: await store.getJson(choicesKey) ?? {},
    // SavingsMonitor's own keys.
    expected: ((await store.getJson('bills.expected'))?['keys'] as List? ?? [])
        .whereType<String>()
        .toSet(),
    stopped: await store.getJson('bills.stopped') ?? {},
    foodTags: (await loadRules()).tags,
    balance: await LastBalance.load(store, now),
    moves: await SavedMoves.load(store),
    fund: fund == null
        ? null
        : (target: fund.settings.target, left: fund.left),
    goal: goal.target == null ? null : (target: goal.target!, left: goal.left),
    quick: await loadQuickChoices(now),
    cashOut: cashOut,
  );
}

/// Expense categories, with how often he typed something into each in the last
/// 90 days. Payments Kerb imported don't count.
Future<List<QuickChoice>> loadQuickChoices(DateTime now) async {
  final Expression<int> count = database.transactions.transactionPk.count();
  final query = database.selectOnly(database.transactions)
    ..addColumns([database.transactions.categoryFk, count])
    ..where(database.transactions.amount.isSmallerThanValue(0) &
        database.transactions.dateCreated.isBiggerThanValue(
            now.subtract(const Duration(days: 90))) &
        (database.transactions.methodAdded.isNull() |
            database.transactions.methodAdded
                .equalsValue(MethodAdded.appLink)))
    ..groupBy([database.transactions.categoryFk]);
  final Map<String?, int> uses = {
    for (final TypedResult r in await query.get())
      r.read(database.transactions.categoryFk): r.read(count) ?? 0
  };
  final Map<String, String?> icons = {
    for (final TransactionCategory c in await database.getAllCategories())
      c.categoryPk: c.emojiIconName == null ? c.iconName : null
  };
  return [
    for (final c in await const DbKerbSources().getExpenseCategories())
      QuickChoice(c, icon: icons[c.pk], uses: uses[c.pk] ?? 0)
  ];
}
