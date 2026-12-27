import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime d(int y, int m, int day) => DateTime(y, m, day);

Matcher isDay(int y, int m, int day) => predicate<DateTime>(
    (t) => t.year == y && t.month == m && t.day == day,
    "is ${isoDate(DateTime(y, m, day))}");

KerbTxn txn(double amount, DateTime date,
        {String cat = "1", bool transfer = false, String? id}) =>
    KerbTxn(
        id: id ?? "${date.toIso8601String()}$amount",
        amount: amount,
        date: date,
        categoryPk: cat,
        isTransfer: transfer);

void main() {
  group('calendar helpers', () {
    test('daysBetween ignores BST changes and time of day', () {
      // BST starts 29 Mar 2026 (a 23-hour day) and ends 25 Oct 2026.
      expect(daysBetween(d(2026, 3, 28), d(2026, 3, 30)), 2);
      expect(daysBetween(d(2026, 10, 24), d(2026, 10, 26)), 2);
      expect(daysBetween(DateTime(2026, 3, 29, 23, 59), d(2026, 3, 30)), 1);
      expect(daysBetween(d(2025, 12, 31), d(2026, 1, 1)), 1);
    });

    test('addDays lands on midnight of the right date across BST', () {
      expect(addDays(d(2026, 3, 28), 1), isDay(2026, 3, 29));
      expect(addDays(d(2026, 3, 28), 2), isDay(2026, 3, 30));
      expect(addDays(d(2026, 3, 30), 2).hour, 0);
      expect(addDays(d(2026, 10, 24), 2), isDay(2026, 10, 26));
      expect(addDays(d(2026, 10, 24), 2).hour, 0);
    });

    test('bank holiday list only contains weekdays', () {
      for (final String s in englandWalesBankHolidays) {
        expect(isWeekend(parseIsoDate(s)!), isFalse, reason: s);
      }
      expect(isEnglandWalesBankHoliday(d(2025, 8, 25)), isTrue);
      expect(isEnglandWalesBankHoliday(d(2026, 12, 28)), isTrue);
      expect(isEnglandWalesBankHoliday(d(2026, 12, 29)), isFalse);
    });
  });

  group('fixed day of month', () {
    const PaydaySettings on31 = PaydaySettings(
        rule: PaydayRule.fixedDay, dayOfMonth: 31, skipBankHolidays: false);

    test('31st clamps to 28 Feb in a non-leap year (2027)', () {
      // 28 Feb 2027 is a Sunday.
      expect(
          paydayForMonth(
              on31.copyWith(weekendToPreviousFriday: false), 2027, 2),
          isDay(2027, 2, 28));
      // ...and with the weekend rule, paid Friday 26 Feb.
      expect(paydayForMonth(on31, 2027, 2), isDay(2027, 2, 26));
    });

    test('31st clamps to 29 Feb in a leap year (2028)', () {
      expect(paydayForMonth(on31, 2028, 2), isDay(2028, 2, 29)); // Tuesday
    });

    test('31st clamps to the 30th in 30-day months', () {
      expect(paydayForMonth(on31, 2026, 4), isDay(2026, 4, 30)); // Thursday
      expect(paydayForMonth(on31, 2026, 6), isDay(2026, 6, 30)); // Tuesday
      expect(paydayForMonth(on31, 2026, 9), isDay(2026, 9, 30)); // Wednesday
      expect(paydayForMonth(on31, 2026, 7), isDay(2026, 7, 31)); // Friday
    });

    test('a weekend payday moves to the Friday before (setting on)', () {
      const PaydaySettings s =
          PaydaySettings(dayOfMonth: 28, skipBankHolidays: false);
      // 28 Nov 2026 is a Saturday, 28 Jun 2026 a Sunday.
      expect(paydayForMonth(s, 2026, 11), isDay(2026, 11, 27));
      expect(paydayForMonth(s, 2026, 6), isDay(2026, 6, 26));
      final PaydaySettings off = s.copyWith(weekendToPreviousFriday: false);
      expect(paydayForMonth(off, 2026, 11), isDay(2026, 11, 28));
    });

    test('a bank holiday payday moves to the working day before', () {
      const PaydaySettings s = PaydaySettings(dayOfMonth: 25);
      // Christmas 2026 is a Friday.
      expect(paydayForMonth(s, 2026, 12), isDay(2026, 12, 24));
      // Boxing Day 2025 (Fri) and Christmas (Thu) are both holidays.
      expect(paydayForMonth(s.copyWith(dayOfMonth: 26), 2025, 12),
          isDay(2025, 12, 24));
      expect(
          paydayForMonth(s.copyWith(skipBankHolidays: false), 2026, 12),
          isDay(2026, 12, 25));
    });

    test('a payday shifted into the previous month is found', () {
      // 1 Aug 2026 is a Saturday: paid Friday 31 Jul.
      const PaydaySettings s =
          PaydaySettings(dayOfMonth: 1, skipBankHolidays: false);
      expect(nextPayday(s, d(2026, 7, 30)), isDay(2026, 7, 31));
      expect(lastPayday(s, d(2026, 7, 31)), isDay(2026, 7, 31));
      expect(nextPayday(s, d(2026, 7, 31)), isDay(2026, 9, 1));
    });
  });

  group('last working day of the month', () {
    const PaydaySettings s = PaydaySettings(rule: PaydayRule.lastWorkingDay);

    test('month ending on a Saturday or Sunday', () {
      expect(paydayForMonth(s, 2026, 2), isDay(2026, 2, 27)); // 28th is Sat
      expect(paydayForMonth(s, 2026, 10), isDay(2026, 10, 30)); // 31st is Sat
      expect(paydayForMonth(s, 2027, 1), isDay(2027, 1, 29)); // 31st is Sun
      expect(paydayForMonth(s, 2026, 3), isDay(2026, 3, 31)); // Tuesday
    });

    test('Aug 2025: last working day is Fri 29 Aug (25 Aug bank holiday)', () {
      expect(isEnglandWalesBankHoliday(d(2025, 8, 25)), isTrue);
      expect(paydayForMonth(s, 2025, 8), isDay(2025, 8, 29));
    });

    test('Aug 2026 ends on the bank holiday Monday: paid Fri 28 Aug', () {
      expect(paydayForMonth(s, 2026, 8), isDay(2026, 8, 28));
      expect(paydayForMonth(s.copyWith(skipBankHolidays: false), 2026, 8),
          isDay(2026, 8, 31));
    });

    test('period and days left', () {
      final DateRange p = currentPayPeriod(s, d(2026, 9, 10));
      expect(p.start, isDay(2026, 8, 28));
      expect(p.end, isDay(2026, 9, 30));
      expect(daysLeftIncludingToday(p, d(2026, 9, 10)), 20);
    });
  });

  group('every 4 weeks', () {
    test('across the year end', () {
      final PaydaySettings s = PaydaySettings(
          rule: PaydayRule.fourWeekly, anchorDate: d(2025, 12, 12));
      final DateRange p = currentPayPeriod(s, d(2025, 12, 31));
      expect(p.start, isDay(2025, 12, 12));
      expect(p.end, isDay(2026, 1, 9));
      expect(daysLeftIncludingToday(p, d(2025, 12, 31)), 9);
      expect(currentPayPeriod(s, d(2026, 1, 9)).start, isDay(2026, 1, 9));
      expect(currentPayPeriod(s, d(2026, 1, 9)).end, isDay(2026, 2, 6));
    });

    test('across BST start (29 Mar 2026) with no drift', () {
      final PaydaySettings s = PaydaySettings(
          rule: PaydayRule.fourWeekly, anchorDate: d(2026, 3, 13));
      final DateRange p = currentPayPeriod(s, d(2026, 3, 29));
      expect(p.start, isDay(2026, 3, 13));
      expect(p.end, isDay(2026, 4, 10));
      expect(p.end.weekday, DateTime.friday);
      expect(p.end.hour, 0);
      expect(daysLeftIncludingToday(p, d(2026, 3, 29)), 12);
      expect(daysLeftIncludingToday(p, DateTime(2026, 3, 29, 23, 30)), 12);
      expect(daysLeftIncludingToday(p, d(2026, 4, 9)), 1);
    });

    test('across BST end (25 Oct 2026) with no drift', () {
      final PaydaySettings s = PaydaySettings(
          rule: PaydayRule.fourWeekly, anchorDate: d(2026, 10, 9));
      final DateRange p = currentPayPeriod(s, d(2026, 10, 25));
      expect(p.start, isDay(2026, 10, 9));
      expect(p.end, isDay(2026, 11, 6));
      expect(p.end.weekday, DateTime.friday);
      expect(daysLeftIncludingToday(p, d(2026, 10, 25)), 12);
      expect(daysLeftIncludingToday(p, DateTime(2026, 10, 25, 1, 30)), 12);
    });

    test('two years of paydays stay on Fridays, 28 days apart', () {
      final PaydaySettings s = PaydaySettings(
          rule: PaydayRule.fourWeekly,
          anchorDate: d(2026, 1, 2),
          skipBankHolidays: false);
      final List<DateTime> days = upcomingPaydays(s, d(2026, 1, 2), 27);
      expect(days.first, isDay(2026, 1, 30));
      DateTime prev = d(2026, 1, 2);
      for (final DateTime p in days) {
        expect(p.weekday, DateTime.friday, reason: isoDate(p));
        expect(daysBetween(prev, p), 28, reason: isoDate(p));
        expect(p.hour, 0);
        prev = p;
      }
    });

    test('anchor in the future counts backwards', () {
      final PaydaySettings s = PaydaySettings(
          rule: PaydayRule.fourWeekly, anchorDate: d(2026, 2, 6));
      final DateRange p = currentPayPeriod(s, d(2026, 1, 1));
      expect(p.start, isDay(2025, 12, 12));
      expect(p.end, isDay(2026, 1, 9));
    });
  });

  group('days left', () {
    const PaydaySettings s = PaydaySettings(dayOfMonth: 28);

    test('on payday itself the new period has started', () {
      // Fri 28 Nov 2025 is payday. Next: 28 Dec is a Sunday -> Fri 26 Dec,
      // Boxing Day -> Thu 25 Dec, Christmas -> Wed 24 Dec.
      final DateRange p = currentPayPeriod(s, d(2025, 11, 28));
      expect(p.start, isDay(2025, 11, 28));
      expect(p.end, isDay(2025, 12, 24));
      expect(daysLeftIncludingToday(p, d(2025, 11, 28)), 26);
    });

    test('the day before payday has 1 day left', () {
      final DateRange p = currentPayPeriod(s, d(2025, 11, 27));
      expect(p.end, isDay(2025, 11, 28));
      expect(daysLeftIncludingToday(p, DateTime(2025, 11, 27, 22)), 1);
    });
  });

  group('safe to spend', () {
    const PaydaySettings s = PaydaySettings(
        dayOfMonth: 28, expectedIncome: 1500, setAside: 300);
    final DateTime now = DateTime(2025, 12, 1, 14, 30); // Mon 1 Dec

    test('with no spending', () {
      final SafeToSpend r = computeSafeToSpend(s, const [], now);
      expect(r.daysLeft, 23); // 1 Dec .. 23 Dec, payday Wed 24 Dec
      expect(r.budget, 1200);
      expect(r.safeToSpendToday, closeTo(52.17, 0.001)); // 1200 / 23
      expect(r.isOverspent, isFalse);
    });

    test('recomputed as he spends; transfers and other periods ignored', () {
      final SafeToSpend r = computeSafeToSpend(
        s,
        [
          txn(-100, DateTime(2025, 11, 28, 18)),
          txn(-20, DateTime(2025, 12, 1, 9)), // today
          txn(-500, DateTime(2025, 11, 29), transfer: true),
          txn(1500, DateTime(2025, 11, 28, 6)), // salary
          txn(-999, DateTime(2025, 11, 27)), // previous period
          txn(-999, DateTime(2025, 12, 24)), // next period
        ],
        now,
      );
      expect(r.spent, closeTo(120, 0.001));
      expect(r.spentToday, closeTo(20, 0.001));
      expect(r.remaining, closeTo(1080, 0.001));
      expect(r.perDayToPayday, closeTo(46.95, 0.001)); // 1080 / 23
      // Of today's 47.82, 20 has gone.
      expect(r.safeToSpendToday, closeTo(27.82, 0.001));
      expect(r.dailyAllowanceAtStartOfToday, closeTo(47.82, 0.001));
      expect(r.leftForToday, closeTo(27.82, 0.001));
      expect(r.actualIncome, closeTo(1500, 0.001));
    });

    test('overtime counts only when the toggle is on', () {
      final PaydaySettings withOt = s.copyWith(expectedOvertime: 230);
      expect(computeSafeToSpend(withOt, const [], now).budget, 1200);
      expect(
          computeSafeToSpend(withOt.copyWith(countOvertime: true), const [], now)
              .budget,
          1430);
    });

    test('actual income above expected is used only with the setting', () {
      final List<KerbTxn> paid = [txn(1650, DateTime(2025, 11, 28))];
      expect(computeSafeToSpend(s, paid, now).income, 1500);
      expect(
          computeSafeToSpend(
                  s.copyWith(useActualIncomeIfHigher: true), paid, now)
              .income,
          1650);
      // Lower actual income never reduces the expectation.
      expect(
          computeSafeToSpend(s.copyWith(useActualIncomeIfHigher: true),
                  [txn(900, DateTime(2025, 11, 28))], now)
              .income,
          1500);
    });

    test('overspent shows £0 and how much over', () {
      final SafeToSpend r = computeSafeToSpend(
          s, [txn(-1312.50, DateTime(2025, 11, 30))], now);
      expect(r.isOverspent, isTrue);
      expect(r.safeToSpendToday, 0);
      expect(r.overBy, closeTo(112.50, 0.001));
      expect(r.leftForToday, 0);
    });

    test('over today but not over the period', () {
      final SafeToSpend r =
          computeSafeToSpend(s, [txn(-80, DateTime(2025, 12, 1, 10))], now);
      expect(r.isOverspent, isFalse);
      expect(r.leftForToday, lessThan(0)); // allowance 52.17 - 80
      expect(r.safeToSpendToday, 0);
      expect(r.perDayToPayday, closeTo(48.69, 0.001)); // 1120 / 23
    });

    test("a refund today is spread to payday, not all for today", () {
      final SafeToSpend r = computeSafeToSpend(
          s,
          [
            txn(-230, DateTime(2025, 11, 30)),
            KerbTxn(id: 'refund', amount: 230, date: DateTime(2025, 12, 1, 9), categoryPk: '1'),
          ],
          now);
      expect(r.safeToSpendToday, r.perDayToPayday);
      expect(r.safeToSpendToday, lessThan(60));
    });
  });

  group('refunds', () {
    const s = PaydaySettings(expectedIncome: 2000);
    final now = DateTime(2027, 1, 31, 12); // Period 28 Jan to 25 Feb.
    KerbTxn at(int day, double amount, String name, {String cat = '3'}) =>
        KerbTxn(
            id: '$day$amount$name',
            amount: amount,
            date: DateTime(2027, 1, day, 10),
            categoryPk: cat,
            incomeCategory: false,
            name: name);
    SafeToSpend of(List<KerbTxn> txns) => computeSafeToSpend(s, txns, now);

    // Regression: £80 back from a shop left the £80 as spent.
    test('money back from a shop reduces spending', () {
      final r = of([at(29, -80, 'Fake Shoes'), at(30, 80, 'FAKE SHOES LTD')]);
      expect(r.spent, 0);
      expect(r.actualIncome, 0);
      expect(r.safeToSpendToday, 76.92); // 2000 / 26
      expect(of([at(29, -80, ''), at(30, 30, '')]).spent, 50);
    });

    test('money from someone else is not a refund', () {
      final r = of([at(29, -900, 'Fake Landlord', cat: 't'),
          at(30, 900, 'Fake Relative', cat: 't')]);
      expect(r.spent, 900);
      expect(r.actualIncome, 900);
    });

    test('never more than was spent there, nor below nothing spent', () {
      final r = of([at(29, -10, 'Fake Friend'), at(30, 500, 'Fake Friend')]);
      expect(r.spent, 0);
      expect(r.actualIncome, 490);
      // Bought last period, refunded in this one: only offsets spending.
      final old = of([at(20, -80, 'Fake Shoes'), at(29, -50, 'Fake Grocer'),
          at(30, 80, 'Fake Shoes')]);
      expect(old.spent, 0);
    });

    test('a refund today does not change what today started with', () {
      final r = of([at(29, -100, 'Fake Shoes'), at(31, -20, 'Fake Shoes'),
          at(31, 100, 'Fake Shoes')]);
      expect(r.spent, 20);
      expect(r.spentToday, -80);
      expect(r.dailyAllowanceAtStartOfToday, 73.07); // 1900 / 26
      expect(r.leftForToday, 153.07);
    });
  });

  group('pay change', () {
    // Paid £1,500 on the 28th until 1 March 2027, then £2,000 on the last
    // working day, with a £1,200 first payslip.
    const old = PaydaySettings(expectedIncome: 1500, setAside: 100);
    final change = PayChange(
        from: d(2027, 3, 1),
        rule: PaydayRule.lastWorkingDay,
        incomePence: 200000,
        firstPence: 120000);
    final s = old.withChange(change);

    test('the current period is untouched, the later ones follow the new pay',
        () {
      final now = DateTime(2027, 2, 3, 12);
      final a = computeSafeToSpend(old, const [], now);
      final b = computeSafeToSpend(s, const [], now);
      expect(b.period, a.period);
      expect(b.budget, a.budget);
      expect(b.safeToSpendToday, a.safeToSpendToday);
      expect(upcomingPaydays(s, now, 4).map(isoDate),
          ['2027-02-26', '2027-03-31', '2027-04-30', '2027-05-28']);
      double income(DateTime at) =>
          computeSafeToSpend(s, const [], at).income;
      expect(income(d(2027, 3, 30)), 1500); // Old pay lasts until 31 March.
      expect(income(d(2027, 3, 31)), 1200);
      expect(income(d(2027, 4, 29)), 1200);
      expect(income(d(2027, 4, 30)), 2000);
      expect(income(d(2028, 4, 30)), 2000);
      expect(computeSafeToSpend(s, const [], d(2027, 4, 30)).setAside, 100);
    });

    test('every day belongs to one period, whichever rules meet', () {
      for (final PaydayRule from in PaydayRule.values) {
        for (final PaydayRule to in PaydayRule.values) {
          for (int i = 0; i < 70; i++) {
            final PaydaySettings mixed = PaydaySettings(
                    rule: from,
                    dayOfMonth: 1,
                    anchorDate: d(2027, 1, 1),
                    expectedIncome: 1500)
                .withChange(PayChange(
                    from: d(2027, 3, 1 + i),
                    rule: to,
                    dayOfMonth: 1,
                    incomePence: 200000));
            DateTime at = d(2027, 1, 15);
            bool isNew = false;
            while (at.isBefore(d(2027, 9, 1))) {
              final DateRange p = currentPayPeriod(mixed, at);
              expect(p.contains(at), isTrue);
              expect(lastPayday(mixed, p.lastDay), p.start);
              expect(p.lengthInDays, inInclusiveRange(1, 66));
              final bool nowNew = mixed.payFor(at).expectedIncome == 2000;
              expect(isNew && !nowNew, isFalse, reason: 'never goes back');
              isNew = nowNew;
              at = p.end;
            }
            expect(isNew, isTrue);
          }
        }
      }
    });

    test('a new payday moved back before the change date still counts once',
        () {
      // 1 May 2027 is a Saturday: paid Fri 30 April under either rule.
      final moved = const PaydaySettings(dayOfMonth: 1, expectedIncome: 1500)
          .withChange(PayChange(
              from: d(2027, 5, 1), dayOfMonth: 1, incomePence: 200000));
      expect(upcomingPaydays(moved, d(2027, 4, 2), 2).map(isoDate),
          ['2027-04-30', '2027-06-01']);
      expect(moved.payFor(d(2027, 4, 30)).expectedIncome, 2000);
      expect(moved.payFor(d(2027, 4, 29)).expectedIncome, 1500);
    });

    test('4-weekly counts from the change; an empty amount keeps the pay', () {
      final weekly = old.withChange(
          PayChange(from: d(2027, 3, 12), rule: PaydayRule.fourWeekly));
      expect(upcomingPaydays(weekly, d(2027, 2, 27), 3).map(isoDate),
          ['2027-03-12', '2027-04-09', '2027-05-07']);
      expect(weekly.payFor(d(2027, 4, 1)).expectedIncome, 1500);
    });

    test('pay on the last old payday is not early pay for the new one', () {
      final close = old.withChange(PayChange(
          from: d(2027, 3, 1), dayOfMonth: 5, incomePence: 200000));
      KerbTxn paid(DateTime at, double amount) => KerbTxn(
          id: '$at', amount: amount, date: at, categoryPk: '11',
          incomeCategory: true);
      final feb = [paid(DateTime(2027, 2, 26, 6), 1500)];
      expect(budgetPayPeriod(close, feb, d(2027, 2, 27)),
          DateRange(d(2027, 2, 26), d(2027, 3, 5)));
      // New pay a day early starts the new period with the new amount.
      final r = computeSafeToSpend(
          close, [...feb, paid(DateTime(2027, 3, 4, 6), 2000)], d(2027, 3, 4));
      expect(r.period, DateRange(d(2027, 3, 4), d(2027, 4, 5)));
      expect(r.income, 2000);
    });

    test('once regular, the new pay replaces the old settings', () {
      expect(s.settled(d(2027, 3, 31)).change, isNotNull);
      final PaydaySettings done = s.settled(d(2027, 4, 30));
      expect(done.change, isNull);
      expect(done.expectedIncome, 2000);
      expect(done.rule, PaydayRule.lastWorkingDay);
      expect(done.setAside, 100);
      expect(
          old
              .withChange(change.copyWith(firstPence: 0))
              .settled(d(2027, 3, 31))
              .change,
          isNull);
    });

    test('saved, and settings from before this load unchanged', () {
      final PaydaySettings back = PaydaySettings.fromJson(s.toJson());
      expect(back.change!.toJson(), change.toJson());
      const saved = {
        'rule': 'lastWorkingDay',
        'dayOfMonth': 28,
        'weekendToPreviousFriday': true,
        'skipBankHolidays': true,
        'anchorDate': null,
        'expectedIncome': 1500.0,
        'expectedOvertime': 0.0,
        'countOvertime': false,
        'setAside': 100.0,
        'useActualIncomeIfHigher': false,
      };
      expect(PaydaySettings.fromJson(saved).toJson(), saved);
      expect(PaydaySettings.fromJson({...saved, 'change': {'from': 'x'}}).change,
          isNull);
    });
  });

  test('settings survive a JSON round trip', () {
    final PaydaySettings s = PaydaySettings(
      rule: PaydayRule.fourWeekly,
      anchorDate: d(2026, 3, 13),
      expectedIncome: 1834.12,
      expectedOvertime: 210,
      countOvertime: true,
      setAside: 400,
      useActualIncomeIfHigher: true,
      weekendToPreviousFriday: false,
      skipBankHolidays: false,
    );
    final PaydaySettings r = PaydaySettings.fromJson(s.toJson());
    expect(r.rule, PaydayRule.fourWeekly);
    expect(r.anchorDate, isDay(2026, 3, 13));
    expect(r.expectedIncome, 1834.12);
    expect(r.countOvertime, isTrue);
    expect(r.weekendToPreviousFriday, isFalse);
    expect(r.skipBankHolidays, isFalse);
    expect(const PaydaySettings().weekendToPreviousFriday, isTrue);
    expect(const PaydaySettings().countOvertime, isFalse);
  });

  group('early pay', () {
    // Regression: payday on the 28th is moved back to Thu 24/12/2026 (25th
    // and 28th are bank holidays), but December pay can land earlier still.
    // Kerb budgeted it as arriving on the 24th: spending from it before then
    // was charged to the old period, and from the 24th it budgeted the full
    // pay again for the new period.
    const s = PaydaySettings(expectedIncome: 2000);
    KerbTxn pay(DateTime d, {double amount = 2000, bool? income = true}) =>
        KerbTxn(id: 'pay-$d', amount: amount, date: d, categoryPk: '11',
            incomeCategory: income);
    KerbTxn spend(String id, DateTime d, double a) =>
        KerbTxn(id: id, amount: -a, date: d, categoryPk: '3');

    final txns = [
      pay(DateTime(2026, 11, 27, 6)), // November pay, on time
      spend('nov', DateTime(2026, 12, 1), 300),
      pay(DateTime(2026, 12, 18, 6)), // December pay, early
      spend('rent', DateTime(2026, 12, 20), 900),
      spend('food', DateTime(2026, 12, 23), 100),
    ];

    test('before the scheduled payday, the new period starts when pay landed',
        () {
      final now = DateTime(2026, 12, 21, 12);
      final r = computeSafeToSpend(
          s, txns.where((t) => t.date.isBefore(now)), now);
      expect(r.period, DateRange(DateTime(2026, 12, 18), DateTime(2027, 1, 28)));
      expect(r.spent, 900);
      expect(r.remaining, 1100);
      expect(r.daysLeft, 38);
    });

    test('after the scheduled payday, earlier spending from that pay still counts',
        () {
      final r = computeSafeToSpend(s, txns, DateTime(2026, 12, 29, 12));
      expect(r.period.start, DateTime(2026, 12, 18));
      expect(r.period.end, DateTime(2027, 1, 28));
      expect(r.spent, 1000);
      expect(r.remaining, 1000);
    });

    test('pay on time, a big gift in Transfers, or a small refund change nothing',
        () {
      final onTime = computeSafeToSpend(
          s, [pay(DateTime(2026, 12, 24, 6))], DateTime(2026, 12, 21, 12));
      expect(onTime.period,
          DateRange(DateTime(2026, 11, 27), DateTime(2026, 12, 24)));
      final gift = computeSafeToSpend(
          s,
          [pay(DateTime(2026, 12, 19), amount: 3000, income: false)],
          DateTime(2026, 12, 21, 12));
      expect(gift.period.start, DateTime(2026, 11, 27));
      final refund = computeSafeToSpend(
          s, [pay(DateTime(2026, 12, 19), amount: 40)], DateTime(2026, 12, 21, 12));
      expect(refund.period.start, DateTime(2026, 11, 27));
      // More than the window early is not this payday's pay.
      final tooEarly = computeSafeToSpend(
          s, [pay(DateTime(2026, 12, 10))], DateTime(2026, 12, 21, 12));
      expect(tooEarly.period.start, DateTime(2026, 11, 27));
    });

    test('the fetch range reaches far enough back to see early pay', () {
      final r = budgetFetchRange(s, DateTime(2026, 12, 29));
      expect(r.contains(DateTime(2026, 12, 18)), isTrue);
      expect(r.contains(DateTime(2027, 1, 27)), isTrue);
    });
  });

  group('balance cap', () {
    const s = PaydaySettings(
        dayOfMonth: 1,
        weekendToPreviousFriday: false,
        skipBankHolidays: false,
        expectedIncome: 3000,
        setAside: 50);
    final now = DateTime(2025, 1, 2, 12); // 30 days left in January
    final synced = DateTime(2025, 1, 2, 8).toUtc();

    test('budget applies when the account has enough', () {
      final r = computeSafeToSpend(s, const [], now,
          balance: LastBalance(pence: 500000, at: synced));
      expect(r.limitedByBalance, isFalse);
      expect(r.safeToSpendToday, r.budgetPerDay);
    });

    test('the balance (less set-aside and the savings hold) caps the figure',
        () {
      final r = computeSafeToSpend(s, const [], now,
          heldPence: 10000, balance: LastBalance(pence: 45000, at: synced));
      // £450 - £50 set aside - £100 held = £300 over 30 days.
      expect(r.balance, 300);
      expect(r.limitedByBalance, isTrue);
      expect(r.safeToSpendToday, 10);
      expect(r.isOverspent, isFalse);
    });

    test('taps logged after the sync come off the synced balance', () {
      final r = computeSafeToSpend(
          s,
          [KerbTxn(id: 'tap', amount: -60, date: DateTime(2025, 1, 2, 11),
              categoryPk: '1')],
          now,
          balance: LastBalance(pence: 35000, at: synced));
      // £350 - £60 tap - £50 set aside = £240 -> £8 a day.
      expect(r.perDayToPayday, 8);
      // Today's allowance started at (£240 + £60) / 30 = £10; £60 spent.
      expect(r.leftForToday, closeTo(-50, 0.01));
      expect(r.safeToSpendToday, 0);
    });

    test('an overdrawn account means nothing is safe to spend', () {
      final r = computeSafeToSpend(s, const [], now,
          balance: LastBalance(pence: -2000, at: synced));
      expect(r.safeToSpendToday, 0);
    });
  });
}
