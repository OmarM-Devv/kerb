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

    test("monthly, on the date he typed even on a bank holiday", () {
      const Bill first = Bill(id: "a", name: "A", pence: 1, day: 1);
      // 1 Jan 2027 is a bank holiday (Friday); 1 May 2027 is a Saturday.
      expect(dues(first, DateTime(2026, 12, 20), DateTime(2027, 3, 2)),
          ["2027-01-01", "2027-02-01", "2027-03-01"]);
      expect(dues(first, DateTime(2027, 4, 20), DateTime(2027, 5, 10)),
          ["2027-05-01"]);
    });

    test("day 31 is clamped to short months", () {
      const Bill last = Bill(id: "a", name: "A", pence: 1, day: 31);
      expect(dues(last, DateTime(2027, 2, 1), DateTime(2027, 4, 1)),
          ["2027-02-28", "2027-03-31"]);
    });

    test("start, end and one-off dates limit when it's due", () {
      final Bill b = Bill(
          id: "a",
          name: "A",
          pence: 1,
          day: 10,
          start: DateTime(2027, 2, 10),
          end: DateTime(2027, 4, 9));
      expect(dues(b, DateTime(2027), DateTime(2028)),
          ["2027-02-10", "2027-03-10"]);
      final Bill once = Bill(
          id: "o",
          name: "O",
          pence: 1,
          schedule: BillSchedule.once,
          anchor: DateTime(2027, 2, 14));
      expect(dues(once, DateTime(2027), DateTime(2028)), ["2027-02-14"]);
      expect(dues(once, DateTime(2027, 2, 15), DateTime(2028)), isEmpty);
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
      const Bill later = Bill(id: "l", name: "Later", pence: 900, day: 26);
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

    // Regression: due Easter Sunday, moved to Thu 25 Mar, dropped on Mon 29
    // Mar and never ticked off when it left on Tue 30 Mar.
    test("rent due over Easter stays held until it leaves", () {
      const Bill easter = Bill(
          id: "e", name: "Rent", pence: 90000, day: 28, keyword: "lettings");
      final DateRange cycle =
          DateRange(DateTime(2027, 3, 15), DateTime(2027, 4, 15));
      BillPlan on(int day, [List<KerbTxn> txns = const []]) =>
          BillPlan([easter], txns, cycle, DateTime(2027, 3, day, 12));
      for (final int day in [16, 28, 29, 30, 31]) {
        expect(on(day).unpaidPence, 90000, reason: "$day Mar");
      }
      expect(on(30).unpaid.single.lateOn(DateTime(2027, 3, 30)), isFalse);
      expect(on(31).unpaid.single.lateOn(DateTime(2027, 3, 31)), isTrue);
      final BillPlan paid =
          on(30, [out(DateTime(2027, 3, 30), 900, "Fake Lettings")]);
      expect(paid.dues.single.paid, isTrue);
      expect(paid.unpaidPence, 0);
      expect(paid.cyclePence, 90000);
    });

    test("a late bill stays held into the next pay period until settled", () {
      final Bill tracked = rent.copyWith(added: DateTime(2027, 1, 29));
      final DateRange next =
          DateRange(DateTime(2027, 2, 26), DateTime(2027, 3, 25));
      final DateTime day = DateTime(2027, 3, 2, 12);
      final KerbTxn coffee = out(DateTime(2027, 1, 30), 3, "Fake Cafe");
      BillPlan on(Bill b, [KerbTxn? t]) =>
          BillPlan([b], [coffee, if (t != null) t], next, day);
      List<String> unpaid(BillPlan p) =>
          p.unpaid.map((d) => isoDate(d.due)).toList();
      expect(unpaid(on(tracked)), ["2027-02-10", "2027-03-10"]);
      expect(on(tracked).cyclePence, 100000);
      // Paid late in the old period: no longer this pay's problem.
      final BillPlan before =
          on(tracked, out(DateTime(2027, 2, 20), 500, "Landlord"));
      expect(unpaid(before), ["2027-03-10"]);
      expect(before.cyclePence, 50000);
      // Paid late in this period: comes out of this pay.
      final BillPlan now =
          on(tracked, out(DateTime(2027, 3, 1), 500, "Landlord"));
      expect(unpaid(now), ["2027-03-10"]);
      expect(now.cyclePence, 100000);
      expect(unpaid(on(tracked.copyWith(dismissed: {"2027-02-10"}))),
          ["2027-03-10"]);
      // Last month's is chased even without history. Older ones aren't: Kerb
      // can't say they weren't paid.
      final Bill older = rent.copyWith(added: DateTime(2026, 6, 1));
      expect(unpaid(BillPlan([older], [], next, day)),
          ["2027-02-10", "2027-03-10"]);
      expect(BillPlan.historyFrom([tracked], next.start),
          DateTime(2027, 1, 1));
    });

    test("a bill listed after its due date isn't chased for it", () {
      final Bill added = rent.copyWith(added: DateTime(2027, 2, 15));
      expect(plan([added], [], DateTime(2027, 2, 16)).unpaid, isEmpty);
    });

    test("no payee: only the bill's name ticks it off, else Kerb asks", () {
      const Bill blind = Bill(id: "b", name: "Gym", pence: 1000, day: 10);
      final DateTime later = DateTime(2027, 2, 20);
      int held(List<KerbTxn> txns) => plan([blind], txns, later).unpaidPence;
      expect(held([]), 1000);
      expect(held([out(DateTime(2027, 2, 16), 10.5, "Fake Gym")]), 0);
      for (final (int day, double amount, bool asks) in [
        (12, 10, true),
        (10, 10.5, true),
        (16, 10, true),
        (10, 14, false),
        (3, 10, false),
      ]) {
        final BillPlan p =
            plan([blind], [out(DateTime(2027, 2, day), amount, "Someone")], later);
        expect(p.unpaidPence, 1000);
        expect(p.toCheck, hasLength(asks ? 1 : 0), reason: "$day $amount");
      }
      final BillPlan marked =
          plan([blind.copyWith(dismissed: {"2027-02-10"})], [], later);
      expect(marked.unpaid, isEmpty);
    });

    test("moving home: both rents and the deposit are held, then drop out", () {
      final List<Bill> bills = [
        Bill(id: "old", name: "Old rent", pence: 60000, day: 1,
            keyword: "oldlet", end: DateTime(2027, 2, 1)),
        Bill(id: "new", name: "New rent", pence: 70000, day: 15,
            keyword: "newlet", start: DateTime(2027, 2, 15)),
        Bill(id: "dep", name: "Deposit", pence: 80000, keyword: "newlet",
            schedule: BillSchedule.once, anchor: DateTime(2027, 2, 8)),
      ];
      final DateTime payday = DateTime(2027, 1, 28, 12);
      expect(plan(bills, [], payday).unpaidPence, 210000);
      final DateRange next =
          DateRange(DateTime(2027, 2, 26), DateTime(2027, 3, 25));
      final BillPlan after = BillPlan(bills, [
        out(DateTime(2027, 2, 1), 600, "Fake Oldlet"),
        out(DateTime(2027, 2, 8), 800, "Fake Newlet"),
        out(DateTime(2027, 2, 15), 700, "Fake Newlet"),
      ], next, next.start);
      expect(after.unpaid.map((d) => d.bill.id), ["new"]);
      expect(after.unpaidPence, 70000);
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
    Forecast forecast(List<Entry> rows,
            {List<Bill> listed = const [], DateRange? cycle}) =>
        Forecast(settings, const [], 0, rows, FoodRules({}), now, {},
            listed: BillPlan(
                listed,
                [
                  for (final Entry e in rows)
                    KerbTxn(
                        id: "${e.when}${e.name}",
                        amount: e.pence / 100,
                        date: e.when,
                        categoryPk: "x",
                        name: e.name)
                ],
                cycle ?? period,
                now),
            payPeriod: cycle);
    Entry bill(DateTime d, int pence) =>
        Entry(d, "Fake Energy", "Bills", -pence, source: "bills");

    // Regression: only the larger of the two was held, so £60 of energy
    // disappeared behind £500 of listed rent.
    test("listed and detected bills are both held, the same one once", () {
      final List<Entry> rows = [bill(DateTime(2027, 1, 10), 6000)];
      int held(List<Bill> listed) => forecast(rows, listed: listed).billsHeld;
      expect(held([]), 6000);
      expect(held([rent]), 56000);
      const Bill energy = Bill(
          id: "e", name: "Power", pence: 6000, day: 12, keyword: "energy");
      expect(held([energy]), 6000);
      expect(held([rent, energy]), 56000);
      // Listed under another name: the same amount on the day it's due.
      const Bill vague = Bill(id: "v", name: "Heating", pence: 6000, day: 11);
      expect(held([vague]), 6000);
      // Only one of two payments of the same amount is that bill.
      final Entry twin = Entry(DateTime(2027, 1, 11), "Fake Water", "Bills",
          -6000,
          source: "bills");
      expect(forecast([...rows, twin], listed: [vague]).billsHeld, 12000);
      // A dearer payment due then to the same payee is the same bill.
      const Bill rise = Bill(
          id: "e", name: "Power", pence: 9000, day: 12, keyword: "energy");
      expect(held([rise]), 9000);
    });

    // Regression: after moving out, old rent stayed held with nothing he could
    // do. Kerb can't tell late from stopped, so it holds it until he says.
    test("old rent is released by its last date or by saying it stopped", () {
      Entry old(int month) =>
          Entry(DateTime(2027, month, 1), "Fake Oldlet", "Bills", -70000,
              source: "bills");
      int held(List<Entry> rows, DateTime at,
              {DateTime? end, Map<String, dynamic> stopped = const {}}) =>
          Forecast(
          settings, const [], 0, rows, FoodRules({}), at, {},
          stopped: stopped,
          listed: BillPlan([
            if (end != null)
              Bill(id: "o", name: "Rent", pence: 70000, day: 1,
                  keyword: "oldlet", end: end)
          ], const [], currentPayPeriod(settings, at), at)).billsHeld;
      final List<Entry> regular = [old(-1), old(0), old(1)];
      expect(held(regular, DateTime(2027, 2, 5, 12)), 70000);
      expect(held(regular, DateTime(2027, 2, 6, 12)), 70000);
      expect(held([old(1)], DateTime(2027, 2, 6, 12)), 70000);
      const Map<String, dynamic> stopped = {"fake oldlet": "2027-02-06"};
      expect(held(regular, DateTime(2027, 2, 6, 12), stopped: stopped), 0);
      expect(held([old(1)], DateTime(2027, 2, 6, 12), stopped: stopped), 0);
      // Paying them again later starts it again.
      expect(
          held([...regular, old(3)], DateTime(2027, 3, 26, 12),
              stopped: stopped),
          70000);
      // One that ended long before Kerb looked is not brought back.
      expect(held(regular, DateTime(2027, 3, 2, 12)), 0);
      expect(
          held(regular, DateTime(2027, 1, 28, 12), end: DateTime(2027, 1, 31)),
          0);
    });

    test("savings advice leaves enough for a newly listed bill", () {
      const PaydaySettings pay = PaydaySettings(expectedIncome: 2000);
      final DateTime payday = DateTime(2027, 1, 28, 12);
      // £600 a cycle of irregular groceries, and nothing about rent yet.
      final List<Entry> rows = [
        for (final (int m, int d) in [(-2, 28), (-1, 3), (0, 9), (1, 2)])
          Entry(DateTime(2027, m, d), "Fake Grocer", "Groceries", -60000,
              source: "groceries")
      ];
      Forecast on(List<Bill> bills) => Forecast(
          pay, const [], 0, rows, FoodRules({}), payday, {},
          listed: BillPlan(bills, const [], currentPayPeriod(pay, payday),
              payday));
      final int before = on([]).current.savings;
      const Bill newRent = Bill(
          id: "n", name: "Rent", pence: 90000, day: 1, keyword: "newlet");
      final Forecast f = on([newRent]);
      expect(f.current.bills, 90000);
      expect(f.current.savings, before - 90000);
      expect(f.listed!.shortfall(200000 - f.current.savings), isNull);
      expect(f.upcoming(1).single.bills, 90000);
      final Bill ending = Bill(
          id: "n", name: "Rent", pence: 90000, day: 1, keyword: "newlet",
          end: DateTime(2027, 2, 1));
      expect(on([ending]).upcoming(1).single.bills, 0);
    });

    test("a listed bill lowers both the budget and the balance figure", () {
      const LastBalance? none = null;
      double safe(int held, LastBalance? b) => computeSafeToSpend(
              settings, const [], now,
              heldPence: held, balance: b)
          .safeToSpendToday;
      final LastBalance balance = LastBalance(pence: 60000, at: now.toUtc());
      final int held = forecast([], listed: [rent]).extraHeld;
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

    // Regression: pay on 18 Dec for a 24 Dec payday, with £700 rent to come.
    // Rent due between the two dates was missed, and as that pay lasts to 28
    // Jan it has to cover January's rent on the 22nd as well.
    test("early pay never makes rent look spendable", () {
      const PaydaySettings pay = PaydaySettings(expectedIncome: 2000);
      // What's left to spend, with rent paid on [day] of the last [months].
      double left(int day, int months, DateTime at,
          {bool decemberPaid = false, Bill? listed}) {
        final List<Entry> rows = [
          Entry(DateTime(2026, 9, 1), "Fake Start", "Other", 100),
          Entry(DateTime(2026, 11, 27), "Fake Pay", "Income", 200000),
          Entry(DateTime(2026, 12, 18), "Fake Pay", "Income", 200000),
          for (int m = 0; m < months; m++)
            Entry(DateTime(2026, 11 - m, day), "Fake Landlord", "Bills", -70000,
                source: "bills"),
          if (decemberPaid)
            Entry(DateTime(2026, 12, day), "Fake Landlord", "Bills", -70000,
                source: "bills"),
        ];
        final List<KerbTxn> txns = [
          for (final Entry e in rows)
            KerbTxn(
                id: "${e.when}",
                amount: e.pence / 100,
                date: e.when,
                categoryPk: "x",
                incomeCategory: e.pence > 0,
                name: e.name)
        ];
        final DateRange cycle = budgetPayPeriod(pay, txns, at);
        expect(cycle, DateRange(DateTime(2026, 12, 18), DateTime(2027, 1, 28)));
        final Forecast f = Forecast(
            pay, const [], 0, rows, FoodRules({}), at, {},
            payPeriod: cycle,
            listed: BillPlan(
                [if (listed != null) listed], txns, cycle, at));
        return computeSafeToSpend(pay, txns, at,
                heldPence: f.extraHeld,
                balance: LastBalance(
                    pence: 200000 - (decemberPaid ? 70000 : 0),
                    at: at.toUtc()))
            .remaining +
            f.current.savings / 100;
      }

      final DateTime soon = DateTime(2026, 12, 21, 12);
      final DateTime after = DateTime(2026, 12, 23, 12);
      for (final int months in [1, 3]) {
        expect(left(28, months, soon), 1300);
        expect(left(22, months, soon), 600);
        expect(left(22, months, after, decemberPaid: true), 600);
      }
      const Bill rent = Bill(
          id: "r", name: "Rent", pence: 70000, day: 22, keyword: "landlord");
      expect(left(22, 3, soon, listed: rent), 600);
      expect(left(22, 3, after, listed: rent, decemberPaid: true), 600);
      expect(left(22, 0, soon, listed: rent), 600);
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
    // Bills from before Kerb noted when they were listed.
    expect(back.map((b) => b.added), [null, null]);
    expect((await bills.loadTracked(DateTime(2027, 1, 28))).first.added,
        DateTime(2027, 1, 28));
    expect((await bills.loadTracked(DateTime(2027, 2, 26))).first.added,
        DateTime(2027, 1, 28));
    await bills.markPaid("w", [DateTime(2027, 2, 5)]);
    expect((await bills.load()).last.dismissed, {"2027-02-05"});
    final Bill dated = Bill(
        id: "d",
        name: "Dated",
        pence: 1,
        start: DateTime(2027, 2, 1),
        end: DateTime(2027, 6, 1));
    expect(Bill.fromJson(dated.toJson())!.toJson(), dated.toJson());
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

  testWidgets("a one-off cost, and marking a late bill paid", (tester) async {
    final InMemoryKerbStore store = InMemoryKerbStore();
    await BillsStore(store).put(rent);
    final BillPlan plan =
        BillPlan([rent], const [], period, DateTime(2027, 2, 16));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: BillsBody(store: store, plan: plan)))));
    await tester.pumpAndSettle();
    expect(find.text("Due Wed 10 Feb, not seen leaving yet"), findsOneWidget);
    await tester.tap(find.text("Mark paid"));
    await tester.pumpAndSettle();
    expect(find.text("Mark paid"), findsNothing);
    expect((await BillsStore(store).load()).single.dismissed, {"2027-02-10"});

    // Editing keeps the mark, and can end the bill.
    await tester.tap(find.text("Rent"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey("billEnd")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("OK"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    final Bill ended = (await BillsStore(store).load()).single;
    expect(ended.end, dateOnly(DateTime.now()));
    expect(ended.dismissed, {"2027-02-10"});

    await tester.tap(find.byKey(const ValueKey("kerbAddBill")));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey("billName")), "Deposit");
    await tester.enterText(find.byKey(const ValueKey("billAmount")), "800");
    await tester.tap(find.byKey(const ValueKey("billSchedule")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Once").last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey("billEnd")), findsNothing);
    await tester.tap(find.byKey(const ValueKey("billAnchor")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("OK"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    final Bill deposit = (await BillsStore(store).load()).last;
    expect(deposit.schedule, BillSchedule.once);
    expect(deposit.anchor, dateOnly(DateTime.now()));
    expect(deposit.added, dateOnly(DateTime.now()));
  });

  testWidgets("one tap answers a question or says a payment has stopped",
      (tester) async {
    final InMemoryKerbStore store = InMemoryKerbStore();
    const Bill mum = Bill(id: "m", name: "Mum", pence: 5000, day: 1);
    await BillsStore(store).put(mum);
    final List<KerbTxn> txns = [out(DateTime(2027, 2, 1), 50, "A Person")];
    final BillPlan plan = BillPlan([mum], txns, period, now);
    final Forecast f = Forecast(
        settings, const [], 0,
        [
          for (final int m in [11, 12])
            Entry(DateTime(2026, m, 1), "Fake Energy", "Bills", -6000,
                source: "bills")
        ],
        FoodRules({}), DateTime(2027, 1, 10), {},
        payPeriod: DateRange(DateTime(2026, 12, 24), DateTime(2027, 1, 28)));
    final List<String> stopped = [];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: Column(children: [
      BillsCard(plan: plan, missing: f.late.length),
      BillsBody(
          store: store,
          plan: plan,
          expected: f.late,
          onStopped: (s) async => stopped.add(s.key)),
    ])))));
    await tester.pumpAndSettle();
    expect(
        find.text("Tap to check 2 bills. They’re held back until you do."),
        findsOneWidget);
    expect(find.text("Was this your Mum?"), findsOneWidget);
    expect(
        find.text("£50 to A Person on Mon 1 Feb. Due Mon 1 Feb, £50."),
        findsOneWidget);
    await tester.tap(find.text("Yes"));
    await tester.pumpAndSettle();
    expect(find.text("Was this your Mum?"), findsNothing);
    final Bill known = (await BillsStore(store).load()).single;
    expect(known.keyword, "A Person");
    expect(BillPlan([known.copyWith(dismissed: {})], txns, period, now).unpaid,
        isEmpty);

    expect(f.late.single.name, "Fake Energy");
    await tester.ensureVisible(find.text("Stopped"));
    await tester.tap(find.text("Stopped"));
    await tester.pumpAndSettle();
    expect(stopped, ["fake energy"]);
    expect(find.text("Stopped"), findsNothing);
  });

  testWidgets("ticking off or stopping the wrong one can be undone",
      (tester) async {
    final InMemoryKerbStore store = InMemoryKerbStore();
    await BillsStore(store).put(rent);
    final BillPlan plan = BillPlan([rent], const [], period, now);
    final SpottedBill gym = SpottedBill("fake gym", "Fake Gym", 3000, 12)
      ..unpaid = 3000
      ..expected = DateTime(2027, 2, 12);
    final List<String> log = [];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: BillsBody(
      store: store,
      plan: plan,
      expected: [gym],
      onStopped: (s) async => log.add("stopped"),
      onNotStopped: (s) async => log.add("back"),
    )))));
    await tester.pumpAndSettle();
    expect(find.text("Expected about Fri 12 Feb, like last time"),
        findsOneWidget);
    await tester.tap(find.text("Mark paid"));
    await tester.pumpAndSettle();
    expect(find.text("Rent marked as paid"), findsOneWidget);
    await tester.tap(find.text("Undo"));
    await tester.pumpAndSettle();
    expect((await BillsStore(store).load()).single.dismissed, isEmpty);
    expect(find.text("Mark paid"), findsOneWidget);

    await tester.tap(find.text("Stopped"));
    await tester.pumpAndSettle();
    expect(find.text("Fake Gym not held back any more"), findsOneWidget);
    await tester.tap(find.text("Undo"));
    await tester.pumpAndSettle();
    expect(log, ["stopped", "back"]);
    expect(find.text("Stopped"), findsOneWidget);
    expect(find.text("Undo"), findsNothing);
  });
}
