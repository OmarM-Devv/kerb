import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime d(int y, int m, int day, [int h = 12]) => DateTime(y, m, day, h);

KerbTxn txn(double amount, DateTime date,
        {String cat = "dining", bool transfer = false}) =>
    KerbTxn(
        id: "${date.toIso8601String()}$amount$cat",
        amount: amount,
        date: date,
        categoryPk: cat,
        isTransfer: transfer);

void main() {
  group('periods', () {
    test('weeks start on Monday', () {
      // Wed 10 Dec 2025 -> Mon 8 Dec .. Mon 15 Dec.
      expect(weekContaining(d(2025, 12, 10)),
          DateRange(DateTime(2025, 12, 8), DateTime(2025, 12, 15)));
      // Monday itself starts its own week; Sunday ends the previous one.
      expect(weekContaining(d(2025, 12, 8, 0)).start, DateTime(2025, 12, 8));
      expect(weekContaining(d(2025, 12, 14, 23)).start, DateTime(2025, 12, 8));
      expect(weekContaining(d(2025, 12, 15, 0)).start, DateTime(2025, 12, 15));
    });

    test('a week across the year end and across BST start', () {
      expect(weekContaining(d(2026, 1, 1)),
          DateRange(DateTime(2025, 12, 29), DateTime(2026, 1, 5)));
      final DateRange bst = weekContaining(d(2026, 3, 29));
      expect(bst, DateRange(DateTime(2026, 3, 23), DateTime(2026, 3, 30)));
      expect(bst.lengthInDays, 7);
      expect(bst.end.hour, 0);
    });

    test('calendar months, including leap day', () {
      expect(monthContaining(d(2028, 2, 29)),
          DateRange(DateTime(2028, 2, 1), DateTime(2028, 3, 1)));
      expect(monthContaining(d(2028, 2, 29)).contains(d(2028, 2, 29, 23)),
          isTrue);
      expect(monthContaining(d(2027, 2, 28)).lengthInDays, 28);
      expect(monthContaining(d(2025, 12, 31)).end, DateTime(2026, 1, 1));
      expect(monthContaining(d(2025, 12, 31)).contains(d(2026, 1, 1, 0)),
          isFalse);
    });

    test('pay period caps follow payday, else the calendar month', () {
      const PaydaySettings payday =
          PaydaySettings(dayOfMonth: 15, expectedIncome: 1000);
      expect(capRange(CapPeriod.payPeriod, d(2026, 1, 20), payday: payday),
          DateRange(DateTime(2026, 1, 15), DateTime(2026, 2, 13)));
      expect(capRange(CapPeriod.payPeriod, d(2026, 1, 20)),
          monthContaining(d(2026, 1, 20)));
    });
  });

  test('a pay period cap follows pay that landed early, like safe to spend',
      () {
    const PaydaySettings payday =
        PaydaySettings(dayOfMonth: 28, expectedIncome: 1000);
    const CategoryCap cap = CategoryCap(
        categoryPk: "dining", limit: 100, period: CapPeriod.payPeriod);
    final DateTime now = d(2026, 5, 24);
    final List<KerbTxn> txns = [
      txn(-90, d(2026, 5, 10)),
      KerbTxn(
          id: "pay",
          amount: 1000,
          date: d(2026, 5, 21),
          categoryPk: "pay",
          incomeCategory: true),
      txn(-20, d(2026, 5, 23)),
    ];
    final CapStatus s =
        computeCapStatuses([cap], txns, now, payday: payday).single;
    expect(s.range, budgetPayPeriod(payday, txns, now));
    expect(s.spent, 20);
  });

  group('spent', () {
    final DateRange week = weekContaining(d(2025, 12, 10));

    test('sums only expenses in that category inside the period', () {
      final List<KerbTxn> txns = [
        txn(-12.50, d(2025, 12, 8, 0)), // Monday 00:00, inside
        txn(-7.25, d(2025, 12, 14, 23)), // Sunday night, inside
        txn(-30, d(2025, 12, 7, 23)), // previous Sunday
        txn(-30, d(2025, 12, 15, 0)), // next Monday
        txn(-40, d(2025, 12, 10), cat: "groceries"),
        txn(-100, d(2025, 12, 10), transfer: true),
      ];
      expect(capSpent("dining", txns, week), closeTo(19.75, 0.001));
      expect(capSpent("groceries", txns, week), closeTo(40, 0.001));
    });

    test('refunds (positive amounts) reduce spent, never below zero', () {
      expect(
          capSpent(
              "dining",
              [txn(-50, d(2025, 12, 9)), txn(20, d(2025, 12, 10))],
              week),
          closeTo(30, 0.001));
      expect(capSpent("dining", [txn(20, d(2025, 12, 10))], week), 0);
    });
  });

  group('state', () {
    test('ok below 80%, warning from 80%, over from 100%', () {
      expect(capStateFor(79.99, 100), CapState.ok);
      expect(capStateFor(80, 100), CapState.warning);
      expect(capStateFor(99.99, 100), CapState.warning);
      expect(capStateFor(100, 100), CapState.over);
      expect(capStateFor(120, 100), CapState.over);
      // 0.8 * 0.3 is not exact in floating point; whole pence are.
      expect(capStateFor(0.24, 0.30), CapState.warning);
    });
  });

  group('alerts', () {
    const CategoryCap weekly =
        CategoryCap(categoryPk: "dining", limit: 50, period: CapPeriod.weekly);

    List<CapAlert> run(
        CapAlertLedger ledger, List<KerbTxn> txns, DateTime now) {
      final List<CapAlert> alerts = evaluateCapAlerts(
          computeCapStatuses([weekly], txns, now), ledger);
      // Persist and reload like the app does.
      final CapAlertLedger reloaded = CapAlertLedger.fromJson(ledger.toJson());
      ledger.entries
        ..clear()
        ..addAll(reloaded.entries);
      return alerts;
    }

    test('80% and 100% fire once each per period, then reset next period',
        () {
      final CapAlertLedger ledger = CapAlertLedger();
      final List<KerbTxn> txns = [txn(-30, d(2025, 12, 8))];
      final DateTime now = d(2025, 12, 10);

      expect(run(ledger, txns, now), isEmpty); // 60%

      txns.add(txn(-12, d(2025, 12, 9))); // 84%
      final List<CapAlert> a = run(ledger, txns, now);
      expect(a.map((x) => x.threshold), [80]);
      expect(run(ledger, txns, now), isEmpty); // not again

      txns.add(txn(-5, d(2025, 12, 10))); // 94%, still warning
      expect(run(ledger, txns, now), isEmpty);

      txns.add(txn(-10, d(2025, 12, 10))); // 114%
      final List<CapAlert> b = run(ledger, txns, now);
      expect(b.map((x) => x.threshold), [100]);
      expect(b.single.status.overBy, closeTo(7, 0.001));
      expect(run(ledger, txns, now), isEmpty);

      // A refund dips below and spending goes back over: no repeat.
      txns.add(txn(20, d(2025, 12, 11)));
      expect(run(ledger, txns, d(2025, 12, 11)), isEmpty);
      txns.add(txn(-20, d(2025, 12, 12)));
      expect(run(ledger, txns, d(2025, 12, 12)), isEmpty);

      // Next week (Monday 15 Dec) starts clean.
      txns.add(txn(-45, d(2025, 12, 15, 9)));
      expect(run(ledger, txns, d(2025, 12, 15)).map((x) => x.threshold),
          [80]);
    });

    test('jumping straight past 100% sends only the 100% alert', () {
      final CapAlertLedger ledger = CapAlertLedger();
      final List<CapAlert> a =
          run(ledger, [txn(-60, d(2025, 12, 9))], d(2025, 12, 10));
      expect(a.map((x) => x.threshold), [100]);
      expect(run(ledger, [txn(-60, d(2025, 12, 9))], d(2025, 12, 10)),
          isEmpty);
    });

    test('monthly caps reset on the 1st, including after a leap day', () {
      const CategoryCap monthly = CategoryCap(
          categoryPk: "dining", limit: 100, period: CapPeriod.monthly);
      final CapAlertLedger ledger = CapAlertLedger();
      final List<KerbTxn> txns = [
        txn(-85, d(2028, 2, 29, 20)),
        txn(-85, d(2028, 3, 1, 8)),
      ];
      List<int> at(DateTime now) => evaluateCapAlerts(
              computeCapStatuses([monthly], txns, now), ledger)
          .map((a) => a.threshold)
          .toList();
      expect(at(d(2028, 2, 29, 21)), [80]);
      expect(at(d(2028, 2, 29, 22)), isEmpty);
      expect(at(d(2028, 3, 1, 9)), [80]);
    });

    test('changing the limit re-arms alerts in the same period', () {
      final CapAlertLedger ledger = CapAlertLedger();
      final List<KerbTxn> txns = [txn(-45, d(2025, 12, 9))];
      expect(run(ledger, txns, d(2025, 12, 10)).single.threshold, 80);
      const CategoryCap raised = CategoryCap(
          categoryPk: "dining", limit: 55, period: CapPeriod.weekly);
      expect(
          evaluateCapAlerts(
                  computeCapStatuses([raised], txns, d(2025, 12, 10)), ledger)
              .single
              .threshold,
          80);
    });

    test('notification text', () {
      final CapStatus s = CapStatus(
          cap: weekly, range: weekContaining(d(2025, 12, 10)), spent: 57.4);
      final t = capAlertText(
          CapAlert(status: s, threshold: 100), "Eating out", formatGbpCompact);
      expect(t.title, "Eating out cap reached");
      expect(t.body, contains("Over by £7.40 this week"));
      expect(t.body, contains("Resets Mon 15 Dec"));
      final CapStatus w = CapStatus(
          cap: weekly, range: weekContaining(d(2025, 12, 10)), spent: 41);
      final t80 = capAlertText(
          CapAlert(status: w, threshold: 80), "Eating out", formatGbpCompact);
      expect(t80.title, "Eating out: 82% of cap used");
      expect(t80.body, contains("£9 left"));
    });
  });

  test('caps survive a JSON round trip; bad entries are dropped', () {
    const CategoryCap c = CategoryCap(
        categoryPk: "5", limit: 25.5, period: CapPeriod.payPeriod);
    final CategoryCap r = CategoryCap.fromJson(c.toJson())!;
    expect(r.categoryPk, "5");
    expect(r.limit, 25.5);
    expect(r.period, CapPeriod.payPeriod);
    expect(CategoryCap.fromJson({"categoryPk": "5", "limit": 0}), isNull);
    expect(CategoryCap.fromJson("nope"), isNull);
  });
}
