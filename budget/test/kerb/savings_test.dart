import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/home/home_summary_math.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/payday/payday_service.dart';
import 'package:budget/kerb/savings/reserve.dart';
import 'package:budget/kerb/savings/saved_moves.dart';
import 'package:budget/kerb/savings/savings_math.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:flutter_test/flutter_test.dart';
import 'monzo/fake_monzo.dart';

void main() {
  final now = DateTime(2025, 2, 1, 12);
  const pay = PaydaySettings(
      dayOfMonth: 1,
      weekendToPreviousFriday: false,
      skipBankHolidays: false,
      expectedIncome: 1600,
      expectedOvertime: 90,
      setAside: 50);
  const caps = [
    CategoryCap(categoryPk: 'shop', limit: 70, period: CapPeriod.weekly),
    CategoryCap(categoryPk: 'other', limit: 50),
    CategoryCap(categoryPk: 'transit', limit: 80, period: CapPeriod.payPeriod)
  ];
  final rules = FoodRules({'fake lunch'});
  final rows = [
    for (int i = 0; i < 3; i++)
      Entry(DateTime(2024, 11 + i, 5), 'Fake Stream', 'Bills', -800,
          source: 'bills'),
    Entry(DateTime(2025, 1, 4), 'Fake Rent', 'Bills', -60000, categoryId: '6'),
    Entry(DateTime(2025, 1, 31, 23, 59), 'Fake Lunch', 'Other', -890),
    Entry(DateTime(2025, 1, 2), 'Fake Pay', 'Pay', 100000),
  ];
  Forecast forecast(List<Entry> data) =>
      Forecast(pay, caps, 2500, data, rules, now, {});

  test(
      'reserve bills and each recurring charge once, apply weekly and cycle caps',
      () {
    final f = forecast(rows);
    final plan = f.current;
    expect(plan.period.lengthInDays, 28);
    expect(plan.food, 10000);
    expect(plan.caps, 41000);
    expect(plan.bills, 60000);
    expect(plan.subscriptions, 800);
    expect(plan.savings, 43200);
    expect(f.unpaid, 60800);
    expect(plan.income, 160000);
    expect(paydayMessage(plan, formatGbpCompact), contains('£432'));
    expect(PayPlan.fromJson(plan.toJson()).toJson(), plan.toJson());
    expect(f.upcoming(4).first.food, 11072);
    expect(f.upcoming(4).last.period.start, DateTime(2025, 6, 1));
    expect(reminderTime(plan.period.start), DateTime(2025, 2, 1, 9));
  });

  test('new payday releases the old reserve only as bills are paid', () {
    final f = forecast([
      ...rows,
      Entry(now, 'Fake Rent', 'Bills', -60000, source: 'bills'),
      Entry(now, 'Fake Stream', 'Bills', -800, source: 'bills')
    ]);
    expect(f.unpaid, 0);
    expect(f.current.savings, 43200);
    final safe = computeSafeToSpend(
        pay, [KerbTxn(id: 'a', amount: -608, date: now, categoryPk: '6')], now,
        heldPence: f.extraHeld, billsToday: f.paidToday);
    expect(safe.budget, 1118);
    expect(safe.remaining, 510);
    expect(safe.safeToSpendToday, 18.21);
  });

  test(
      'shortfall never recommends moving money and stale subscriptions drop out',
      () {
    final f = forecast([
      Entry(DateTime(2025, 1, 3), 'Fake', 'Bills', -250000, source: 'bills'),
      for (int m = 5; m < 8; m++)
        Entry(DateTime(2024, m, 5), 'Fake Old', 'Subscriptions', -500)
    ]);
    expect(f.current.subscriptions, 0);
    expect(f.current.savings, 0);
    expect(paydayMessage(f.current, formatGbpCompact), isNot(contains('Move')));
  });

  test('four-weekly and adjusted paydays use actual days and opted-in overtime',
      () {
    final s = pay.copyWith(
        rule: PaydayRule.fourWeekly,
        anchorDate: DateTime(2025, 2, 1),
        countOvertime: true);
    final f = Forecast(s, [], 2500, [], rules, now, {});
    expect(f.current.balance, 154000);
    // No history: Kerb can't know his everyday costs, so it suggests nothing.
    expect(f.current.hasHistory, isFalse);
    expect(f.current.savings, 0);
    expect(paydayMessage(f.current, formatGbpCompact),
        allOf(contains('full pay cycle'), isNot(contains('Move'))));
    expect(f.upcoming(1).single.period.start, DateTime(2025, 3, 1));
    final holiday = Forecast(
        pay.copyWith(
            dayOfMonth: 28,
            weekendToPreviousFriday: true,
            skipBankHolidays: true),
        [],
        2500,
        [],
        rules,
        DateTime(2025, 12, 8),
        {});
    expect(holiday.upcoming(1).first.period.start, DateTime(2025, 12, 24));
  });

  test(
      'report excludes new payday, ranks three avoidable merchants and respects needs',
      () {
    final r = Forecast(
        pay,
        [],
        2500,
        [
          ...rows,
          Entry(now, 'Fake Lunch', 'Other', -5000),
          for (final (name, cost) in [
            ('Gifts', 2100),
            ('Fun', 3300),
            ('Greggs', 1000),
            ('Just Eat', 5000)
          ])
            Entry(DateTime(2025, 1, 5), name, 'Other', -cost)
        ],
        rules,
        now,
        {'gifts': 'want', 'fun': 'waste', 'just eat': 'need'}).report;
    expect(r.leaks.map((m) => m.name), ['Fun', 'Gifts', 'Greggs']);
    expect(r.food, 6890);
    expect(r.target, 11072);
    expect(r.kept, 26910);
    expect(r.period.end, DateTime(2025, 2, 1));
    expect(forecast([]).report.hasData, isFalse);
  });

  test(
      'active pots plus manual amount and deadline round trip, clamp the goal bar',
      () async {
    final rig = MonzoTestRig();
    await rig.fake.connect(rig.secrets);
    await rig.sync.run();
    final pots = await rig.service().pots();
    expect(pots, hasLength(1));
    final targets = Targets.fromJson(
        Targets(goal: 30000, other: 5000, by: DateTime(2026, 2, 1)).toJson());
    final progress = GoalProgress(
        target: targets.goal,
        other: targets.other,
        by: targets.by,
        pots: pots.fold<int>(0, (n, p) => n + p.balancePence));
    expect(progress.by, DateTime(2026, 2, 1));
    expect(progress.fraction, 0.5);
    expect(progress.left, 15000);
    expect(const GoalProgress(target: 100, other: 200).fraction, 1);
    expect(const GoalProgress(target: null, other: 0).fraction, 0);
    expect(rig.fake.requestsTo('/pots').single.method, 'GET');
  });

  test('home and Apple Pay use the same reserve and never reuse a stale cycle',
      () async {
    final f = forecast(rows);
    final store = InMemoryKerbStore();
    await PaydayStore(store).save(pay);
    await store.setJson(
        reserveKey,
        reserveJson(f.period,
            held: f.extraHeld, savings: f.current.savings));
    final home = computeHomeSummary(
        payday: pay,
        caps: caps,
        txns: [],
        categoryNames: {},
        now: now,
        heldPence: f.extraHeld);
    final shortcut =
        await loadSafeToSpend(store: store, txns: InMemoryKerbData(), now: now);
    expect(home.budget!.safeToSpendToday, 18.21);
    expect(shortcut!.safeToSpendToday, 18.21);
    expect(await readReserve(store, f.upcoming(1).single.period), isNull);
  });
  // Regression: the balance had to cover planned savings even after they had
  // been moved to a pot, so doing as advised took £20 a day to £0.
  test('moving the savings to a pot does not change safe to spend', () async {
    const s = PaydaySettings(expectedIncome: 2000);
    final payday = DateTime(2027, 1, 28, 12); // 29 days to 26 Feb.
    final period = currentPayPeriod(s, payday);
    final store = InMemoryKerbStore();
    await PaydayStore(store).save(s);
    Future<double> perDay(int balance, {int moved = 0, int bills = 0}) async {
      final held = 142000 + bills;
      await store.setJson(
          reserveKey, reserveJson(period, held: held, savings: 142000));
      await LastBalance.save(store, balance, payday);
      final moves = SavedMoves({})
        ..add('m', moved, payday.subtract(const Duration(hours: 1)))
        // Last period's, and one since the balance was read: neither counts.
        ..add('old', 5000, DateTime(2027, 1, 20))
        ..add('new', 5000, payday.add(const Duration(hours: 1)));
      await moves.save(store, payday);
      final shortcut = await loadSafeToSpend(
          store: store, txns: InMemoryKerbData(), now: payday);
      final home = computeHomeSummary(
          payday: s,
          caps: const [],
          txns: const [],
          categoryNames: const {},
          now: payday,
          heldPence: held,
          balance: await LastBalance.load(store, payday));
      expect(home.budget!.safeToSpendToday, shortcut!.safeToSpendToday);
      return shortcut.safeToSpendToday;
    }

    expect(await perDay(200000), 20); // (2000 - 1420) / 29
    expect(await perDay(58000, moved: 142000), 20);
    expect(await perDay(129000, moved: 71000), 20);
    // £300 short and nothing moved: (1700 - 1420) / 29.
    expect(await perDay(170000), 9.65);
    // Bills still come off the balance: (300 - 145) / 29.
    expect(await perDay(30000, moved: 142000, bills: 14500), 5.34);
    // Notes from one period never apply to the next.
    final next = await LastBalance.load(
        store, period.end.subtract(const Duration(days: 29)));
    expect(next?.savedAlready, 142000);
    expect((await readBalanceNotes(store, period.end, period.end)).saved, 0);
  });

  test('savings plans use the pay that starts each cycle', () {
    final changing = pay.withChange(PayChange(
        from: DateTime(2025, 3, 1),
        dayOfMonth: 1,
        incomePence: 200000,
        firstPence: 90000));
    final f = Forecast(changing, caps, 2500, rows, rules, now, {});
    expect(f.current.toJson(), forecast(rows).current.toJson());
    expect(f.upcoming(3).map((p) => p.income), [90000, 200000, 200000]);
  });

  test('first setup on payday, no duplicates, date changes and old breakdowns',
      () {
    final f = forecast(rows);
    final first = ReminderSchedule(f, now, {});
    expect(first.immediate!.savings, 43200);
    expect(first.future, hasLength(4));
    final resumed = ReminderSchedule(f, now, first.records);
    expect(resumed.immediate, isNull);
    expect(resumed.records, first.records);
    final removed = ReminderSchedule(null, now, resumed.records);
    expect(removed.cancel, hasLength(4));
    expect(removed.records.keys, [f.period.key]);
    final early = ReminderSchedule(f, DateTime(2025, 2, 1, 8), {});
    expect(early.immediate, isNull);
    expect(early.future, hasLength(5));
    expect(
        ReminderSchedule(null, DateTime(2025, 2, 1, 8), early.records).cancel,
        hasLength(5));
    final after = ReminderSchedule(f, DateTime(2025, 2, 2), first.records);
    expect(after.immediate, isNull);
    expect(PayPlan.fromJson(after.records[f.period.key]).savings, 43200);
  });

  test('everyday spending (groceries, transport, rent by transfer) is reserved '
      'before savings, so ordinary spending never shows as over budget', () {
    // Regression: the plan used to subtract only bills, subscriptions, caps
    // and food out. With £1,500 pay it planned ~£1,317 of savings, leaving
    // £183 for a whole month and showing "safe to spend £0.00".
    const s = PaydaySettings(
        dayOfMonth: 1,
        weekendToPreviousFriday: false,
        skipBankHolidays: false,
        expectedIncome: 1500);
    final history = [
      for (int m = 10; m <= 12; m++) ...[
        Entry(DateTime(2024, m, 1, 7), 'Fake Pay', 'Pay', 150000),
        Entry(DateTime(2024, m, 2), 'Fake Landlord', 'Shopping', -60000,
            source: 'transfers'),
        for (int d = 3; d <= 27; d += 7) ...[
          Entry(DateTime(2024, m, d), 'Fake Grocer', 'Groceries', -3000,
              source: 'groceries'),
          Entry(DateTime(2024, m, d + 1), 'Fake Taxi', 'Transit', -2000,
              source: 'transport'),
          Entry(DateTime(2024, m, d + 2), 'Fake Lunch', 'Dining', -900,
              source: 'eating_out'),
        ],
      ],
    ];
    final f = Forecast(s, [], 2500, history, rules, DateTime(2025, 1, 1, 12), {});
    final plan = f.current;
    expect(plan.everydayCycles, 3);
    // Per cycle: rent 600 + 4 x (30 + 20) = £800 of non-food spending must
    // be reserved, whether it lands under subscriptions (regular same-day
    // charges) or everyday spending. Food out is reserved separately.
    expect(plan.subscriptions + plan.living, inInclusiveRange(78000, 84000));
    expect(plan.savings,
        150000 - plan.subscriptions - plan.living - plan.food - plan.bills);
    expect(plan.savings, inInclusiveRange(55000, 62000));

    // Spending like a normal month must not be "over budget".
    final safe = computeSafeToSpend(
        s,
        [
          KerbTxn(id: 'a', amount: -600, date: DateTime(2025, 1, 2), categoryPk: '3'),
          KerbTxn(id: 'b', amount: -50, date: DateTime(2025, 1, 3), categoryPk: '2'),
        ],
        DateTime(2025, 1, 4, 12),
        heldPence: plan.savings);
    expect(safe.isOverspent, isFalse);
    expect(safe.safeToSpendToday, greaterThan(0));

    // A half-imported first cycle is not counted as a frugal month.
    final partial = Forecast(s, [], 2500,
        [Entry(DateTime(2024, 12, 20), 'Fake Grocer', 'Groceries', -1000)],
        rules, DateTime(2025, 1, 1, 12), {});
    expect(partial.current.everydayCycles, 0);
    expect(partial.current.savings, 0);
    expect(PayPlan.fromJson(plan.toJson()).toJson(), plan.toJson());
  });
}
