import 'dart:async';

import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/home/home_summary_math.dart';
import 'package:budget/kerb/home/kerb_home_summary_view.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/savings/reserve.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A database that takes its time.
class _Slow extends InMemoryKerbData {
  _Slow(this.rows);
  final Stream<List<KerbTxn>> rows;
  @override
  Stream<List<KerbTxn>> watchRange(DateRange range) => rows;
}

void main() {
  // Mon 1 Dec 2025: pay period Fri 28 Nov to Tue 23 Dec, payday Wed 24 Dec.
  final DateTime now = DateTime(2025, 12, 1, 9);
  late InMemoryKerbStore store;
  late InMemoryKerbData data;

  setUp(() {
    store = InMemoryKerbStore();
    data = InMemoryKerbData(categories: const [
      CategoryInfo(pk: '1', name: 'Eating out'),
      CategoryInfo(pk: '3', name: 'Shopping'),
    ]);
  });

  Future<void> pump(WidgetTester tester, {VoidCallback? onOpenPayday}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: KerbHomeSummaryView(
            store: store,
            txns: data,
            categories: data,
            clock: () => now,
            onOpenPayday: onOpenPayday,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  }

  testWidgets('prompts to set up payday when not configured', (tester) async {
    int opened = 0;
    await pump(tester, onOpenPayday: () => opened++);
    expect(find.text('Set up your payday budget'), findsOneWidget);
    await tester.tap(find.text('Set up your payday budget'));
    expect(opened, 1);
    await unmount(tester);
  });

  testWidgets('no figure until the payments have been read', (tester) async {
    // Regression: it showed the figure as if nothing had been spent until the
    // database answered.
    await PaydayStore(store).save(const PaydaySettings(expectedIncome: 2300));
    final StreamController<List<KerbTxn>> rows = StreamController();
    await tester.pumpWidget(MaterialApp(
        home: KerbHomeSummaryView(
            store: store,
            txns: _Slow(rows.stream),
            categories: data,
            clock: () => now)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kerbSafeToSpend')), findsNothing);
    rows.add([KerbTxn(id: 'a', amount: -230, date: now, categoryPk: '3')]);
    await tester.pumpAndSettle();
    expect(find.text('£0.00'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets("yesterday's rent makes no room for today's spending",
      (tester) async {
    // Regression: Home kept the rent it left out of yesterday past midnight.
    DateTime clock = DateTime(2025, 12, 1, 22);
    await PaydayStore(store).save(const PaydaySettings(expectedIncome: 2300));
    final DateRange period =
        DateRange(DateTime(2025, 11, 28), DateTime(2025, 12, 24));
    await store.setJson(
        reserveKey,
        reserveJson(period, held: 0, savings: 0, billsToday: 80000, day: clock));
    data.add(KerbTxn(
        id: 'rent', amount: -800, date: DateTime(2025, 12, 1, 8),
        categoryPk: '3'));
    await tester.pumpWidget(MaterialApp(
        home: KerbHomeSummaryView(
            store: store, txns: data, categories: data, clock: () => clock)));
    await tester.pumpAndSettle();
    // £1,500 over 23 days.
    expect(find.text('£65.21'), findsOneWidget);

    clock = DateTime(2025, 12, 2, 0, 5);
    await tester.pump(const Duration(hours: 2, minutes: 5));
    data.add(KerbTxn(id: 'food', amount: -30, date: clock, categoryPk: '3'));
    await tester.pumpAndSettle();
    // £1,500 over 22 days is £68.18, less £30.
    expect(find.text('£38.18'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('says nothing about payday when the home screen asks elsewhere',
      (tester) async {
    HomeSummaryData summary(List<NamedCapStatus> caps) => HomeSummaryData(
        budget: null, overCaps: caps, warningCaps: const []);
    Future<void> show(List<NamedCapStatus> caps) => tester.pumpWidget(
        MaterialApp(
            home: KerbHomeSummaryCard(data: summary(caps), offerSetup: false)));
    await show(const []);
    expect(find.byType(InkWell), findsNothing);
    // Limits he set still warn without one.
    await show([
      NamedCapStatus(
          CapStatus(
              cap: const CategoryCap(
                  categoryPk: '1', limit: 50, period: CapPeriod.monthly),
              range: DateRange(DateTime(2025, 12), DateTime(2026)),
              spent: 60),
          'Eating out')
    ]);
    expect(find.text('Over by £10.00'), findsOneWidget);
    expect(find.textContaining('payday'), findsNothing);
  });

  testWidgets('shows safe to spend and days to payday, updating live',
      (tester) async {
    await PaydayStore(store).save(const PaydaySettings(expectedIncome: 2300));
    await pump(tester);
    expect(find.text('Safe to spend today'), findsOneWidget);
    expect(find.byKey(const ValueKey('kerbSafeToSpend')), findsOneWidget);
    expect(find.textContaining('23 days'), findsWidgets);
    // £2,300 over 23 days = £100 a day.
    expect(find.text('£100.00'), findsOneWidget);

    data.add(KerbTxn(id: 'a', amount: -80, date: now, categoryPk: '3'));
    await tester.pumpAndSettle();
    // Regression: it said £96.52, today's £80 spread over the 23 days.
    expect(find.text('£20.00'), findsOneWidget);
    expect(find.text("Spent £80.00 of today's £100.00"), findsOneWidget);

    data.add(KerbTxn(id: 'b', amount: -150, date: now, categoryPk: '3'));
    await tester.pumpAndSettle();
    expect(find.text('£0.00'), findsOneWidget);
    // (£2,300 - £230) / 22.
    expect(find.textContaining('From tomorrow: £94.09 a day'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('clear over-budget state and over-cap categories',
      (tester) async {
    await PaydayStore(store).save(const PaydaySettings(expectedIncome: 1500));
    await CapsStore(store).saveCaps(const [
      CategoryCap(categoryPk: '1', limit: 50, period: CapPeriod.monthly),
    ]);
    data.add(KerbTxn(id: 'a', amount: -60, date: now, categoryPk: '1'));
    data.add(KerbTxn(
        id: 'b', amount: -1540, date: DateTime(2025, 11, 29), categoryPk: '3'));
    await pump(tester);
    expect(find.textContaining('Over budget by £100.00'), findsOneWidget);
    expect(find.text('Eating out'), findsOneWidget);
    expect(find.text('Over by £10.00'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('safe to spend never exceeds the Monzo balance', (tester) async {
    // Regression: safe to spend came only from expected pay minus spending,
    // so with £2,300 expected it showed £100 a day even with £230 in the
    // account.
    await PaydayStore(store).save(const PaydaySettings(expectedIncome: 2300));
    await LastBalance.save(store, 23000, now.subtract(const Duration(hours: 1)));
    await pump(tester);
    // £230 over 23 days = £10 a day.
    expect(find.text('£10.00'), findsOneWidget);
    expect(find.byKey(const ValueKey('kerbLimitedByBalance')), findsOneWidget);
    await unmount(tester);

    // A stale balance (older than 36 hours) is ignored.
    await LastBalance.save(store, 23000, now.subtract(const Duration(days: 2)));
    await pump(tester);
    expect(find.text('£100.00'), findsOneWidget);
    expect(find.byKey(const ValueKey('kerbLimitedByBalance')), findsNothing);
    await unmount(tester);
  });
}
