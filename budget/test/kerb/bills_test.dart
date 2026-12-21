// Fake names and amounts only.
import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_body.dart';
import 'package:budget/kerb/bills/bills_card.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/savings/savings_math.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const settings = PaydaySettings(expectedIncome: 1500);

// Pay periods: 28 Jan to 26 Feb 2027 (28 Feb is a Sunday).
final now = DateTime(2027, 2, 3, 12);
final period = currentPayPeriod(settings, now);

const rent =
    Bill(id: "r", name: "Rent", pence: 50000, day: 10, keyword: "landlord");

int _n = 0;
KerbTxn out(DateTime d, double amount, String name) => KerbTxn(
    id: "t${_n++}", amount: -amount, date: d, categoryPk: "x", name: name);

void main() {
  group("due dates", () {
    List<String> dues(Bill b, DateTime from, DateTime to) =>
        occurrences(b, DateRange(from, to)).map(isoDate).toList();

    test("monthly, moved before weekends and bank holidays", () {
      const Bill first = Bill(id: "a", name: "A", pence: 1, day: 1);
      // 1 Jan 2027 is a bank holiday (Friday); 1 May 2027 is a Saturday.
      expect(dues(first, DateTime(2026, 12, 20), DateTime(2027, 3, 2)),
          ["2026-12-31", "2027-02-01", "2027-03-01"]);
      expect(dues(first, DateTime(2027, 4, 20), DateTime(2027, 5, 10)),
          ["2027-04-30"]);
    });

    test("day 31 is clamped to short months", () {
      const Bill last = Bill(id: "a", name: "A", pence: 1, day: 31);
      expect(dues(last, DateTime(2027, 2, 1), DateTime(2027, 4, 1)),
          ["2027-02-26", "2027-03-31"]);
    });

    test("weekly and 4-weekly, from a past or future anchor", () {
      for (final int shift in [-56, 0, 56]) {
        final DateTime anchor = addDays(DateTime(2027, 2, 5), shift);
        expect(
            dues(
                Bill(
                    id: "w",
                    name: "W",
                    pence: 1,
                    schedule: BillSchedule.weekly,
                    anchor: anchor),
                DateTime(2027, 2, 3),
                DateTime(2027, 2, 19)),
            ["2027-02-05", "2027-02-12"]);
        expect(
            dues(
                Bill(
                    id: "f",
                    name: "F",
                    pence: 1,
                    schedule: BillSchedule.fourWeekly,
                    anchor: anchor),
                DateTime(2027, 2, 3),
                DateTime(2027, 3, 31)),
            ["2027-02-05", "2027-03-05"]);
      }
    });

    test("weekly keeps its weekday across the clock change", () {
      final Bill b = Bill(
          id: "w",
          name: "W",
          pence: 1,
          schedule: BillSchedule.weekly,
          anchor: DateTime(2027, 3, 26));
      expect(dues(b, DateTime(2027, 3, 20), DateTime(2027, 4, 10)),
          ["2027-03-26", "2027-04-02", "2027-04-09"]);
    });
  });

  group("paid or not", () {
    BillPlan plan(List<Bill> bills, List<KerbTxn> txns, [DateTime? at]) =>
        BillPlan(bills, txns, period, at ?? now);

    test("due before payday is held; after payday is not", () {
      expect(plan([rent], []).unpaidPence, 50000);
      const Bill later = Bill(id: "l", name: "Later", pence: 900, day: 27);
      // 27 Feb is a Saturday: due Fri 26 Feb, which is payday itself.
      expect(plan([later], []).unpaid, isEmpty);
    });

    test("paid when payee, amount and date all match", () {
      BillPlan p(DateTime d, double amount, String name) =>
          plan([rent], [out(d, amount, name)], DateTime(2027, 2, 13));
      final DateTime due = DateTime(2027, 2, 10);
      expect(p(due, 500, "FAKE LANDLORD LTD").unpaidPence, 0);
      expect(p(DateTime(2027, 2, 7), 455, "Landlord").unpaidPence, 0);
      expect(p(due, 440, "Landlord").unpaidPence, 50000);
      expect(p(DateTime(2027, 2, 6), 500, "Landlord").unpaidPence, 50000);
      expect(p(due, 500, "Someone Else").unpaidPence, 50000);
      expect(p(due, -500, "Landlord").unpaidPence, 50000,
          reason: "money coming in never pays a bill");
    });

    test("one payment settles one bill only", () {
      const Bill twin = Bill(
          id: "r2", name: "Rent 2", pence: 50000, day: 11, keyword: "landlord");
      final KerbTxn a = out(DateTime(2027, 2, 11), 500, "Landlord");
      final BillPlan one = plan([rent, twin], [a], DateTime(2027, 2, 11));
      expect(one.unpaidPence, 50000);
      expect(one.dues.singleWhere((d) => d.paid).bill.id, "r2");
      final KerbTxn b = out(DateTime(2027, 2, 11), 500, "Landlord");
      expect(plan([rent, twin], [a, b], DateTime(2027, 2, 11)).unpaidPence, 0);
    });

    test("late bills: held 3 days if recognisable, else assumed paid", () {
      const Bill blind = Bill(id: "b", name: "Blind", pence: 1000, day: 10);
      expect(plan([rent, blind], [], DateTime(2027, 2, 10)).unpaidPence, 51000);
      expect(plan([rent, blind], [], DateTime(2027, 2, 11)).unpaidPence, 50000);
      expect(plan([rent, blind], [], DateTime(2027, 2, 13)).unpaidPence, 50000);
      expect(plan([rent, blind], [], DateTime(2027, 2, 14)).unpaidPence, 0);
    });

    test("shortfall names the first bill not covered", () {
      const Bill phone = Bill(id: "p", name: "Phone", pence: 2000, day: 5);
      final BillPlan p = plan([rent, phone], []);
      expect(p.shortfall(52000), isNull);
      final Shortfall s = p.shortfall(40000)!;
      expect(s.pence, 12000);
      expect(s.first.bill.name, "Rent");
      expect(p.shortfall(-500)!.first.bill.name, "Phone");
      expect(p.shortfall(-500)!.pence, 52500);
      expect(plan([], []).shortfall(-500), isNull);
    });
  });

  group("safe to spend", () {
    Forecast forecast(List<Entry> rows, {int listed = 0, DateRange? cycle}) =>
        Forecast(settings, const [], 0, rows, FoodRules({}), now, {},
            listedUnpaid: listed, payPeriod: cycle);
    Entry bill(DateTime d, int pence) =>
        Entry(d, "Fake Energy", "Bills", -pence, source: "bills");

    test("listed and detected bills are not both held", () {
      final List<Entry> rows = [bill(DateTime(2027, 1, 10), 6000)];
      expect(forecast(rows).billsHeld, 6000);
      expect(forecast(rows, listed: 6000).billsHeld, 6000);
      expect(forecast(rows, listed: 56000).billsHeld, 56000);
    });

    test("a listed bill lowers both the budget and the balance figure", () {
      const LastBalance? none = null;
      double safe(int held, LastBalance? b) => computeSafeToSpend(
              settings, const [], now,
              heldPence: held, balance: b)
          .safeToSpendToday;
      final LastBalance balance = LastBalance(pence: 60000, at: now.toUtc());
      final int held = forecast([], listed: 50000).extraHeld;
      // 23 days left: (1500 - 500) / 23, then (600 - 500) / 23.
      expect(safe(held, none), 43.47);
      expect(safe(held, balance), 4.34);
    });

    // Regression: pay on 18 Dec for a 24 Dec payday started the new budget
    // but still held only the old cycle's (already paid) bills until the 24th.
    test("early pay holds the new cycle's bills straight away", () {
      final DateTime day = DateTime(2026, 12, 21, 12);
      final List<Entry> rows = [
        Entry(DateTime(2026, 11, 27), "Fake Pay", "Income", 150000,
            source: "income"),
        bill(DateTime(2026, 11, 28), 30000),
        Entry(DateTime(2026, 12, 18), "Fake Pay", "Income", 150000,
            source: "income"),
      ];
      final List<KerbTxn> txns = [
        for (final Entry e in rows)
          KerbTxn(
              id: "${e.when}",
              amount: e.pence / 100,
              date: e.when,
              categoryPk: "x",
              incomeCategory: e.pence > 0)
      ];
      final DateRange cycle = budgetPayPeriod(settings, txns, day);
      expect(cycle, DateRange(DateTime(2026, 12, 18), DateTime(2027, 1, 28)));
      final Forecast f = Forecast(
          settings, const [], 0, rows, FoodRules({}), day, {},
          payPeriod: cycle);
      expect(f.paidEarly, isTrue);
      expect(f.unpaid, 30000);
      expect(f.report.period,
          DateRange(DateTime(2026, 11, 27), DateTime(2026, 12, 18)));
      expect(f.upcoming(1).single.period.start, DateTime(2027, 1, 28));

      // One payday reminder for the early pay, none left for the 24th.
      final String old = isoDate(DateTime(2026, 12, 24));
      final ReminderSchedule first =
          ReminderSchedule(f, day, {old: f.current.toJson()});
      expect(first.immediate?.period.key, "2026-12-18");
      expect(first.cancel, [DateTime(2026, 12, 24)]);
      expect(ReminderSchedule(f, day, first.records).immediate, isNull);
    });

    test("without early pay the cycle is the scheduled one", () {
      final Forecast f = forecast([], cycle: period);
      expect(f.paidEarly, isFalse);
      expect(f.report.period, forecast([]).report.period);
      expect(f.upcoming(1).single.period.start, period.end);
    });
  });

  test("bills survive a round trip; broken ones are dropped", () async {
    final InMemoryKerbStore store = InMemoryKerbStore();
    final BillsStore bills = BillsStore(store);
    final Bill weekly = Bill(
        id: "w",
        name: "Weekly",
        pence: 700,
        schedule: BillSchedule.weekly,
        anchor: DateTime(2027, 2, 5));
    await bills.put(rent);
    await bills.put(weekly);
    await bills.put(const Bill(id: "r", name: "New rent", pence: 51000));
    final List<Bill> back = await bills.load();
    expect(back.map((b) => b.name), ["New rent", "Weekly"]);
    expect(back.last.anchor, DateTime(2027, 2, 5));
    await bills.remove("r");
    expect((await bills.load()).single.id, "w");
    await store.setJson(BillsStore.key, {
      "bills": [
        3,
        {"id": "x", "name": "", "pence": 5},
        {"id": "y", "name": "No date", "pence": 5, "schedule": "weekly"}
      ]
    });
    expect(await bills.load(), isEmpty);
  });

  testWidgets("card shows the shortfall and paid ticks", (tester) async {
    const Bill phone =
        Bill(id: "p", name: "Phone", pence: 2000, day: 1, keyword: "phoneco");
    final BillPlan plan = BillPlan([rent, phone],
        [out(DateTime(2027, 2, 1), 20, "Fake PhoneCo")], period, now);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: BillsCard(plan: plan, shortfall: plan.shortfall(40000)))));
    expect(find.text("Short by £100 before payday"), findsOneWidget);
    expect(find.textContaining("Not enough for Rent (£500)"), findsOneWidget);
    expect(find.text("£500 still to leave before Fri 26 Feb"), findsOneWidget);
    expect(find.text("Paid"), findsOneWidget);
  });

  testWidgets("add, edit and delete a bill", (tester) async {
    final InMemoryKerbStore store = InMemoryKerbStore();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(child: BillsBody(store: store)))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey("kerbAddBill")));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey("billName")), "Gym");
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    expect(find.text("Enter an amount, e.g. 12.50."), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey("billAmount")), "12.50");
    await tester.enterText(find.byKey(const ValueKey("billDay")), "40");
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    expect(find.text("Enter a day from 1 to 31."), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey("billDay")), "12");
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    expect(find.text("£12.50"), findsOneWidget);
    expect((await BillsStore(store).load()).single.day, 12);

    await tester.tap(find.text("Gym"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Delete"));
    await tester.pumpAndSettle();
    expect(await BillsStore(store).load(), isEmpty);
  });
}
