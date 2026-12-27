// Fake names and amounts only. A real Cashew database, filled by a fake Monzo
// sync, so every place that shows the money figures is checked on the same
// numbers: home, the savings page, the bills card and the Apple Pay message.

import 'dart:ffi';
import 'dart:io';

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_page.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/home/home_summary_math.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/cashew_monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_service.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/review/data.dart';
import 'package:budget/kerb/savings/saved_moves.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/savings/savings_page.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'monzo/fake_monzo.dart';

bool _hasSqlite() {
  if (!Platform.isLinux) return true;
  try {
    DynamicLibrary.open('libsqlite3.so');
    return true;
  } catch (_) {
    return false;
  }
}

const PaydaySettings pay = PaydaySettings(expectedIncome: 2000);

void main() {
  if (!_hasSqlite()) {
    test('figures agree', () {}, skip: 'libsqlite3.so not installed');
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  late MonzoTestRig rig;
  late MonzoSync sync;
  int n = 0;

  void tx(DateTime at, String name, int pence, String category) =>
      rig.fake.addTx(fakeTx('tx_${n++}', at, pence,
          merchant: name, category: category));

  Future<void> update(DateTime now, {required int balance}) async {
    rig.fake.now = now.toUtc();
    await sync.run();
    await LastBalance.save(rig.store, balance, now);
    await savings.update(await readEntries(DateTime(2026, 1), now),
        FoodRules({}), const Targets(food: 0), now);
  }

  /// The Apple Pay message and the home card, which must match [savings].
  Future<SafeToSpend> everywhere(DateTime now) async {
    const DbKerbSources txns = DbKerbSources();
    final SafeToSpend tap =
        (await loadSafeToSpend(store: rig.store, txns: txns, now: now))!;
    final SafeToSpend home = computeHomeSummary(
            payday: pay,
            caps: const [],
            txns: await txns
                .getRange(coveringRange(const [], now, payday: pay)),
            categoryNames: const {},
            now: now,
            heldPence: savings.forecast!.extraHeld,
            balance: await LastBalance.load(rig.store, now))
        .budget!;
    for (final SafeToSpend s in [tap, home]) {
      expect(s.safeToSpendToday, savings.safe!.safeToSpendToday);
      expect(s.leftForToday, savings.safe!.leftForToday);
      expect(s.daysLeft, savings.safe!.daysLeft);
    }
    return tap;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sharedPreferences = await SharedPreferences.getInstance();
    appStateSettings = {"sharedBudgets": false, "selectedWalletPk": "0"};
    database = FinanceDatabase(NativeDatabase.memory());
    int order = 0;
    for (final String pk in ["0", "1", "2", "3", "6", "11"]) {
      await database.into(database.categories).insert(
          CategoriesCompanion.insert(
              categoryPk: Value(pk),
              name: "Category $pk",
              order: order++,
              income: Value(pk == "11")));
    }
    rig = MonzoTestRig(now: DateTime(2027, 2, 1, 12).toUtc());
    await rig.fake.connect(rig.secrets);
    KerbStore.instance = rig.store;
    sync = MonzoSync(
        api: rig.api,
        ledger: const CashewMonzoLedger(),
        store: rig.store,
        categoriser: MerchantCategoriser(rig.store),
        now: () => rig.fake.now);
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s.approvedAt = rig.fake.now.subtract(const Duration(minutes: 1));
    await s.save(rig.store);
    await PaydayStore(rig.store).save(pay);
    await BillsStore(rig.store).put(Bill(
        id: 'p', name: 'Phone', pence: 2000, day: 10, keyword: 'phoneco',
        added: DateTime(2027, 1, 20)));

    // Two whole pay periods (62 days) with £620 of groceries: £10 a day.
    for (final DateTime d in [
      DateTime(2026, 11, 27, 1), DateTime(2026, 12, 24, 1), //
      DateTime(2027, 1, 28, 1)
    ]) {
      tx(d, 'Fake Job', 200000, 'income');
    }
    tx(DateTime(2026, 12, 5, 12), 'Fake Grocer', -27000, 'groceries');
    tx(DateTime(2027, 1, 9, 12), 'Fake Grocer', -35000, 'groceries');
    // Rent he never listed, on the 1st: Kerb spots it.
    tx(DateTime(2026, 12, 1, 2), 'Fake Landlord', -80000, 'bills');
    tx(DateTime(2027, 1, 4, 2), 'Fake Landlord', -80000, 'bills');
  });
  tearDown(() => database.close());

  test('rent day: every figure agrees and rent is not today\'s spending',
      () async {
    final DateTime before = DateTime(2027, 1, 31, 20);
    await update(before, balance: 200000);
    // 29 days: £2,000 - £800 rent - £20 phone - £290 everyday.
    expect(savings.forecast!.current.savings, 89000);
    expect(savings.forecast!.billsHeld, 82000);
    expect((await everywhere(before)).remaining, 290);

    final DateTime now = DateTime(2027, 2, 1, 12);
    tx(DateTime(2027, 2, 1, 2), 'Fake Landlord', -80000, 'bills');
    tx(DateTime(2027, 2, 1, 9), 'Fake Cafe', -500, 'eating_out');
    await update(now, balance: 119500);
    final SafeToSpend s = await everywhere(now);
    // (£290 - £5) over 25 days; today started at £290 / 25 = £11.60.
    expect(s.perDayToPayday, 11.4);
    expect(s.safeToSpendToday, 6.6);
    expect(s.spentToday, 5);
    expect(s.leftForToday, 6.6);
    expect(s.limitedByBalance, isFalse);
    expect(savings.moved, 0);

    // Moving the savings changes nothing but the plan's progress.
    final SavedMoves moves = await SavedMoves.load(rig.store)
      ..add('pot', 89000, now.subtract(const Duration(minutes: 5)));
    await moves.save(rig.store, now);
    await update(now, balance: 30500);
    expect((await everywhere(now)).safeToSpendToday, 6.6);
    expect(savings.moved, 89000);
  });

  testWidgets('the cards show the same bills and savings that are held back',
      (tester) async {
    Future<void> at(int balance) => tester.runAsync(
        () => update(DateTime(2027, 1, 31, 20), balance: balance));
    await at(200000);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListView(children: const [
      KerbBillsCard(),
      SavingsCard.row(),
    ]))));
    expect(find.text('£820 still to leave before Fri 26 Feb'), findsOneWidget);
    expect(find.text('Fake Landlord'), findsOneWidget);
    expect(find.text('Thu 4 Feb'), findsOneWidget);
    expect(find.text('£890 planned this period'), findsOneWidget);
    expect(find.byKey(const ValueKey('kerbShortfall')), findsNothing);

    // £500 can't cover the rent Kerb spotted.
    await at(50000);
    await tester.pump();
    expect(find.text('Short by £320 before payday'), findsOneWidget);
    expect(find.textContaining('Not enough for Fake Landlord (£800)'),
        findsOneWidget);

    savings.moved = 89000;
    await tester.pumpWidget(const MaterialApp(home: SavingsPage()));
    expect(find.text('Save £890 this cycle'), findsOneWidget);
    expect(find.text('Done. It has left your Monzo balance.'), findsOneWidget);
    savings.moved = 40000;
    await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: const SavingsPage()));
    expect(find.text('£400 moved, £490 to go'), findsOneWidget);
  });

  test('saying a payment stopped can be taken back', () async {
    final DateTime now = DateTime(2027, 1, 31, 20);
    await update(now, balance: 200000);
    final rent = savings.forecast!.expecting.single;
    savings.clock = () => now;
    addTearDown(() => savings.clock = DateTime.now);
    await savings.stopExpecting(rent);
    await update(now, balance: 200000);
    expect(savings.forecast!.billsHeld, 2000);
    await savings.stopExpecting(rent, undo: true);
    await update(now, balance: 200000);
    expect(savings.forecast!.billsHeld, 82000);
  });
}
