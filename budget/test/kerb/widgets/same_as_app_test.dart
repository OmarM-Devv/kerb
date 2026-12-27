// The widgets must say exactly what the app says. Runs a real database through
// the app's own monitors and home card on one side and the widget figures on
// the other, for today and for each day ahead. Fake names and amounts only.

import 'dart:math';

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/food/food_app.dart';
import 'package:budget/kerb/home/home_summary_math.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/review/data.dart';
import 'package:budget/kerb/savings/saved_moves.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/kerb/widgets/snapshot.dart';
import 'package:budget/kerb/widgets/widget_publisher.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restore/phone.dart' show whyNoSqlite;

void main() {
  final String? skip = whyNoSqlite();
  TestWidgetsFlutterBinding.ensureInitialized();
  late InMemoryKerbStore store;
  final started = DateTime(2026, 11, 3);

  Future<void> add(DateTime at, String name, int pence, String category) =>
      database.into(database.transactions).insert(TransactionsCompanion.insert(
          name: name,
          amount: pence / 100,
          note: '',
          categoryFk: category,
          dateCreated: Value(at),
          income: Value(pence > 0),
          paid: const Value(true)));

  setUp(() async {
    if (skip != null) return;
    SharedPreferences.setMockInitialValues({});
    sharedPreferences = await SharedPreferences.getInstance();
    appStateSettings = {'sharedBudgets': false, 'selectedWalletPk': '0'};
    KerbStore.instance = store = InMemoryKerbStore();
    database = FinanceDatabase(NativeDatabase.memory());
    int order = 0;
    for (final pk in ['0', '1', '2', '3', '4', '5', '6', '11']) {
      await database.into(database.categories).insert(
          CategoriesCompanion.insert(
              categoryPk: Value(pk),
              name: 'Category $pk',
              order: order++,
              income: Value(pk == '11')));
    }
    await database.into(database.wallets).insert(WalletsCompanion.insert(
        walletPk: const Value('0'),
        name: 'Bank',
        order: 0,
        currency: const Value('gbp')));
    await store.setString('started', started.toIso8601String());
  });
  tearDown(() async {
    if (skip == null) await database.close();
  });

  /// What the app would show if it were opened at [now]: FoodMonitor's steps,
  /// then the home card's own sum.
  Future<(SafeToSpend, FoodWeek)> app(DateTime now) async {
    final targets = Targets.fromJson(await store.getJson(Targets.key));
    final entries =
        await readEntries(DateTime(started.year, started.month - 12), now);
    final rules = await loadRules();
    await savings.update(entries, rules, targets, now);
    final payday = await PaydayStore(store).load();
    final caps = await CapsStore(store).loadCaps();
    final home = computeHomeSummary(
        payday: payday,
        caps: caps,
        txns: await const DbKerbSources()
            .getRange(coveringRange(caps, now, payday: payday)),
        categoryNames: const {},
        now: now,
        heldPence: savings.forecast?.extraHeld ?? 0,
        balance: await LastBalance.load(store, now));
    return (
      home.budget!,
      FoodWeek(entries, rules, now, started, targets.day, targets.food)
    );
  }

  Map<String, dynamic> shown((SafeToSpend, FoodWeek) a) {
    final (s, f) = a;
    final double left = min(s.remaining, s.balance ?? s.remaining);
    return {
      'today': (s.safeToSpendToday * 100).round(),
      'left': max(0, (left * 100).round()),
      if (!s.isOverspent && s.balance != null && s.balance! < s.remaining)
        'budget': (s.remaining * 100).round(),
      'daysToPayday': s.daysLeft,
      'over': s.isOverspent,
      'week': f.spent,
      'cap': f.limit,
      'streak': f.streak,
      'month': f.monthSpent,
    };
  }

  Map<String, dynamic> widget(Map<String, dynamic> snapshot, int n) {
    final Map<String, dynamic> d = (snapshot['days'] as List)[n];
    return {
      ...d['safe'] as Map<String, dynamic>,
      'week': d['week']['spent'],
      'cap': d['week']['cap'],
      'streak': d['week']['streak'],
      'month': d['month']['spent'],
    };
  }

  // Rent and a phone bill fall due soon after today, then payday.
  DateTime rentDay(DateTime d, DateTime now) =>
      workingDayOnOrAfter(DateTime(d.year, d.month, now.day + 1));
  bool phoneDay(DateTime d, DateTime now) => d.day == now.day + 2;

  /// Six months of invented spending, different for each [seed].
  Future<void> fill(int seed, DateTime now) async {
    final r = Random(seed);
    for (DateTime d = DateTime(2026, 6, 1);
        !d.isAfter(now);
        d = addDays(d, 1)) {
      Future<void> at(int hour, String name, int pence, String cat) async {
        final t = DateTime(d.year, d.month, d.day, hour, r.nextInt(60));
        if (!t.isAfter(now)) await add(t, name, pence, cat);
      }

      if (r.nextInt(3) == 0) await at(13, 'Fake Kebabs', -r.nextInt(1500), '1');
      if (r.nextInt(4) == 0) await at(18, 'Fake Foods', -r.nextInt(4000), '2');
      if (r.nextInt(6) == 0) await at(9, 'Fake Trains', -r.nextInt(900), '4');
      if (r.nextInt(9) == 0) await at(15, 'Fake Shop', -r.nextInt(6000), '3');
      if (r.nextInt(30) == 0) await at(16, 'Fake Shop', 1999, '3');
      if (d == rentDay(d, now)) await at(1, 'Fake Landlord', -65000, '3');
      if (phoneDay(d, now)) await at(3, 'Fake Phone', -1500, '6');
      if (d.day == 14) await at(3, 'Fake Films', -1099, '5');
    }
    final settings = PaydaySettings(
        expectedIncome: 1700 + seed * 211,
        dayOfMonth: now.day + 7,
        setAside: seed * 20);
    await PaydayStore(store).save(settings);
    for (DateTime d = nextPayday(settings, DateTime(2026, 6));
        !d.isAfter(now);
        d = nextPayday(settings, d)) {
      await add(DateTime(d.year, d.month, d.day, 2), 'Fake Job',
          170000 + seed * 21100, '11');
    }
    await store.setJson(Targets.key,
        Targets(
            // Half of them with nothing left over to plan to save.
            food: seed < 3 ? 1500 + seed * 700 : 60000, day: 1 + seed % 7).toJson());
    await store.setJson(foodTagsKey, {'fake films': true});
    await store.setJson(choicesKey, {'fake shop': 'want'});
    await BillsStore(store).put(Bill(
        id: 'rent',
        name: 'Rent',
        pence: 65000,
        day: now.day + 1,
        keyword: 'Landlord',
        added: DateTime(2026, 11, 3)));
    if (seed.isOdd) {
      await CapsStore(store).setCap(const CategoryCap(
          categoryPk: '2', limit: 40, period: CapPeriod.weekly));
    }
  }

  for (int seed = 0; seed < 6; seed++) {
    final now = DateTime(2026, 12, 1 + seed * 3, 12 + seed, 30);

    test('today, to the penny (fixture $seed)', () async {
      await fill(seed, now);
      if (seed != 2) {
        await LastBalance.save(store, 75000 + seed * 21000,
            now.subtract(const Duration(hours: 3)));
      }
      if (seed > 2) {
        final moves = SavedMoves({}, complete: true)
          ..add('fake', 9000, now.subtract(const Duration(hours: 20)));
        await moves.save(store, now);
      }
      final expected = shown(await app(now));
      final snapshot = buildWidgetSnapshot(await loadWidgetInputs(now));
      expect(widget(snapshot, 0), expected);
      expect(snapshot['days'][0]['nextBill']['name'], 'Rent');
    }, skip: skip);

    test('each day ahead, as if Kerb were opened then (fixture $seed)',
        () async {
      await fill(seed, now);
      await app(now);
      final snapshot = buildWidgetSnapshot(await loadWidgetInputs(now));
      final payday = nextPayday((await PaydayStore(store).load())!, now);
      for (int n = 1; n < widgetDays; n++) {
        final day = DateTime(now.year, now.month, now.day + n, 8);
        if (isSameDay(day, payday)) {
          // By payday the bills due before it have really been paid.
          for (DateTime d = addDays(now, 1);
              d.isBefore(payday);
              d = addDays(d, 1)) {
            if (d == rentDay(d, now)) await add(d, 'Fake Landlord', -65000, '3');
            if (phoneDay(d, now)) await add(d, 'Fake Phone', -1500, '6');
          }
        }
        expect(widget(snapshot, n), shown(await app(day)),
            reason: 'day $n, ${isoDate(day)}, payday ${isoDate(payday)}');
      }
    }, skip: skip);
  }
}
