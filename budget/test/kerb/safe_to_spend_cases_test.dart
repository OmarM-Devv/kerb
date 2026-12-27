// Fake names and amounts only. Whole pay periods, worked out by hand: paid
// £2,000 on the 28th, so 24 Dec 2026 to 27 Jan 2027, with rent on the 1st.
import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_service.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/savings/reserve.dart';
import 'package:budget/kerb/savings/savings_math.dart';
import 'package:flutter_test/flutter_test.dart';

const pay = PaydaySettings(expectedIncome: 2000);
DateTime d(int y, int m, int day) => DateTime(y, m, day);

int _n = 0;
KerbTxn tx(DateTime at, String name, int pounds,
        {bool pay = false, bool transfer = false}) =>
    KerbTxn(
        id: 't${_n++}',
        amount: pounds.toDouble(),
        date: DateTime(at.year, at.month, at.day, 9),
        categoryPk: 'x',
        isTransfer: transfer,
        incomeCategory: pay,
        name: name);
KerbTxn paid(DateTime at) => tx(at, 'Fake Job', 2000, pay: true);
final december = paid(d(2026, 12, 24));

Bill rent({int pounds = 800, int day = 1, String payee = 'Landlord'}) => Bill(
    id: 'rent',
    name: 'Rent',
    pence: pounds * 100,
    day: day,
    keyword: payee,
    added: d(2026, 6, 1));

/// Rent leaving every month from June, up to [until].
List<KerbTxn> rentSince(DateTime until, {int day = 1, int pounds = 800}) => [
      for (DateTime due = d(2026, 6, day);
          workingDayOnOrAfter(due).isBefore(until);
          due = DateTime(due.year, due.month + 1, day))
        tx(workingDayOnOrAfter(due), 'Fake Landlord', -pounds)
    ];

BillPlan planOf(List<Bill> bills, List<KerbTxn> txns, DateTime now,
        {PaydaySettings settings = pay}) =>
    BillPlan(bills, txns, budgetPayPeriod(settings, txns, now), now);

/// What the home card says is left until payday, in pounds.
double left(List<Bill> bills, List<KerbTxn> txns, DateTime now,
    {PaydaySettings settings = pay, int? balance, int savings = 0, int moved = 0}) {
  final plan = planOf(bills, txns, now, settings: settings);
  final safe = computeSafeToSpend(settings, txns, now,
      heldPence: plan.unpaidPence + savings * 100,
      balance: balance == null
          ? null
          : LastBalance(
              pence: balance * 100,
              at: now.toUtc(),
              savedAlready: moved * 100,
              carried: plan.carriedPence));
  final b = safe.balance ?? safe.remaining;
  final v = b < safe.remaining ? b : safe.remaining;
  return v < 0 ? 0 : v;
}

void main() {
  group('never too much', () {
    test('rent that bounced is owed again', () {
      final txns = [
        ...rentSince(d(2027, 1, 6)),
        december,
        tx(d(2027, 1, 5), 'Fake Landlord', 800)
      ];
      final now = d(2027, 1, 10);
      expect(left([rent()], txns, now), 1200);
      expect(left([rent()], txns, now, balance: 2000), 1200);
      // Tried again and it went through.
      expect(
          left([rent()], [...txns, tx(d(2027, 1, 8), 'Fake Landlord', -800)],
              now, balance: 1200),
          1200);
      // A small refund from the same payee isn't the rent coming back.
      expect(
          planOf([rent()], [
            ...rentSince(d(2027, 1, 6)),
            tx(d(2027, 1, 5), 'Fake Landlord', 50)
          ], now)
              .unpaid,
          isEmpty);
    });

    test('rent due on a bank holiday before it was listed is still to leave',
        () {
      // Due Fri 1 Jan, listed Sun 3 Jan, leaves Mon 4 Jan.
      final b = rent().copyWith(added: d(2027, 1, 3));
      expect(left([b], [december], d(2027, 1, 3), balance: 2000), 1200);
      final late = rent().copyWith(added: d(2027, 1, 5));
      expect(left([late], [december], d(2027, 1, 5)), 2000);
    });

    test('no figure on payday until the new bills are worked out', () async {
      final store = InMemoryKerbStore();
      await PaydayStore(store).save(pay);
      final old = DateRange(d(2026, 12, 24), d(2027, 1, 28));
      await store.setJson(
          reserveKey, reserveJson(old, held: 80000, savings: 0));
      final data = InMemoryKerbData(txns: [paid(d(2027, 1, 28))]);
      Future<SafeToSpend?> on(DateTime day) =>
          loadSafeToSpend(store: store, txns: data, now: day);
      expect((await on(d(2027, 1, 27)))!.remaining, 1200);
      expect(await on(d(2027, 1, 28)), isNull);
    });

    test('an old balance still limits this pay period, not the next', () async {
      final store = InMemoryKerbStore();
      await PaydayStore(store).save(pay);
      Future<double> on(DateTime now, {required DateTime read}) async {
        final period = currentPayPeriod(pay, now);
        await store.setJson(
            reserveKey, reserveJson(period, held: 0, savings: 0));
        await LastBalance.save(store, 10000, read);
        final s = await loadSafeToSpend(
            store: store, txns: InMemoryKerbData(), now: now);
        return s!.balance ?? s.remaining;
      }

      // £100 left on 10 Feb, and Monzo can't be reached from then on.
      final read = d(2027, 2, 10);
      expect(await on(d(2027, 2, 11), read: read), 100);
      expect(await on(d(2027, 2, 13), read: read), 100);
      expect(await on(d(2027, 2, 25), read: read), 100);
      // New pay has come in since.
      expect(await on(d(2027, 2, 28), read: read), 2000);
      // Read on payday, maybe before the pay landed.
      expect(await on(d(2027, 1, 31), read: d(2027, 1, 28)), 2000);
    });

    test('bills that left today only count for today', () async {
      final store = InMemoryKerbStore();
      final now = d(2027, 2, 1), period = currentPayPeriod(pay, now);
      await store.setJson(reserveKey,
          reserveJson(period, held: 0, savings: 0, billsToday: 500, day: now));
      Future<int> on(DateTime x) async =>
          (await readBalanceNotes(store, x, x)).billsToday;
      expect(await on(now), 500);
      expect(await on(d(2027, 2, 2)), 0);
    });

    test('rent Kerb spotted itself stays held when it is late', () {
      List<Entry> rows(int first, int last) => [
            for (int m = first; m <= last; m++)
              Entry(DateTime(2026, m, 1), 'Fake Landlord', 'Bills', -80000,
                  source: 'bills')
          ];
      Forecast on(DateTime now, List<Entry> rows,
              {Set<String> expected = const {},
              Map<String, dynamic> stopped = const {}}) =>
          Forecast(pay, const [], 0, rows, FoodRules({}), now, {},
              stillExpected: expected, stopped: stopped);
      for (final first in [7, 11]) {
        for (final now in [d(2027, 1, 5), d(2027, 1, 6), d(2027, 1, 14)]) {
          final f = on(now, rows(first, 12));
          expect(f.unpaid, 80000, reason: '$now');
          expect(f.current.savings, lessThanOrEqualTo(120000));
          expect(f.late.single.late, d(2027, 1, 1));
          expect(f.expected, {'fake landlord'});
        }
      }
      // Once Kerb is holding it, it holds it into the next period too, until
      // it's paid or he says it has stopped.
      final next = d(2027, 2, 10);
      expect(on(next, rows(7, 12)).unpaid, 0);
      final held = on(next, rows(7, 12), expected: {'fake landlord'});
      expect(held.unpaid, 160000);
      expect(held.late.single.unpaid, 160000);
      expect(
          on(next, rows(7, 12),
              expected: {'fake landlord'},
              stopped: {'fake landlord': '2027-02-10'}).unpaid,
          0);
      // January's rent paid late still leaves February's to pay.
      for (final amount in [80000, 95000]) {
        final caughtUp = [
          ...rows(7, 12),
          Entry(d(2027, 1, 29), 'Fake Landlord', 'Bills', -amount,
              source: 'bills')
        ];
        // At its new price, if that went up.
        expect(on(next, caughtUp).unpaid, amount);
      }
    });

    test('savings not moved yet are held back from a short balance', () {
      final b = [rent()], txns = [...rentSince(d(2026, 12, 20)), december];
      final now = d(2026, 12, 26);
      double at(int balance, int moved) =>
          left(b, txns, now, savings: 300, balance: balance, moved: moved);
      expect(at(2000, 0), 900);
      expect(at(1700, 0), 600); // £300 short, nothing moved.
      expect(at(1700, 300), 900); // Moved, so not taken off again.
      expect(at(1850, 150), 900);
    });

    test('moving money to his own account never pays a bill', () {
      final mum = Bill(
          id: 'm', name: 'Mum', pence: 20000, day: 28, added: d(2026, 12, 1));
      final keyed = mum.copyWith(keyword: 'savings bank');
      final move =
          tx(d(2026, 12, 26), 'Fake Savings Bank', -200, transfer: true);
      final now = d(2026, 12, 26);
      for (final b in [mum, keyed]) {
        expect(left([b], [december, move], now, balance: 2300), 1800);
        expect(planOf([b], [december, move], now).toCheck, isEmpty);
      }
    });

    test('the exact amount to someone else is a question, not a tick', () {
      final phone = Bill(
          id: 'p', name: 'Phone', pence: 1000, day: 16, added: d(2026, 12, 20));
      final txns = [december, tx(d(2027, 1, 14), 'Fake Cafe', -10)];
      final now = d(2027, 1, 15);
      expect(left([phone], txns, now), 1980);
      final plan = planOf([phone], txns, now);
      expect(plan.toCheck.single.maybe!.name, 'Fake Cafe');
    });

    test('an overdue bill is held even with no earlier transactions', () {
      final b = Bill(
          id: 'b', name: 'Water', pence: 10000, day: 23, keyword: 'waterco',
          added: d(2026, 12, 1));
      // Due 23 Dec, the day before pay, and again on 23 Jan.
      expect(left([b], [december], d(2026, 12, 24)), 1800);
    });
  });

  group('the same figure everywhere, every day', () {
    // Paid £2,000 on 28 Jan. £150 spent, and £100 back from another shop for
    // something bought there before.
    List<KerbTxn> withReturn(DateTime bought) => [
          paid(d(2027, 1, 28)),
          tx(bought, 'Fake Shop', -100),
          tx(d(2027, 1, 29), 'Fake Other', -150),
          tx(d(2027, 1, 29), 'Fake Shop', 100),
        ];
    SafeToSpend on(DateTime now, List<KerbTxn> txns, DateRange loaded) =>
        computeSafeToSpend(
            pay, txns.where((t) => loaded.contains(t.date)), now);

    // Home loads whole calendar months, the Apple Pay message only the pay
    // period, so a purchase from 5 Jan counted for one and not the other, and
    // stopped counting on 1 Feb.
    test('a refund counts the same however much history is loaded', () {
      for (final bought in [d(2027, 1, 5), d(2027, 1, 20)]) {
        final txns = withReturn(bought);
        for (final now in [d(2027, 1, 31), d(2027, 2, 1), d(2027, 2, 20)]) {
          final period = budgetFetchRange(pay, now);
          final month = DateRange(d(now.year, now.month, 1), period.end);
          final year = DateRange(d(2026, 6, 1), period.end);
          for (final loaded in [period, period.union(month), year]) {
            expect(on(now, txns, loaded).spent, 50, reason: '$bought $now');
          }
        }
      }
      // Too long ago to be a return of that.
      final old = withReturn(d(2026, 12, 1));
      expect(on(d(2027, 2, 1), old, DateRange(d(2026, 6, 1), d(2027, 4, 1)))
          .spent, 150);
    });

    // Regression: the first refund used up the purchase that came after it, so
    // the second refund counted for nothing.
    test('money back never uses up a later purchase', () {
      final txns = [
        tx(d(2026, 12, 10), 'Fake Shop', -120),
        tx(d(2027, 1, 5), 'Fake Shop', 120),
        tx(d(2027, 1, 20), 'Fake Shop', -120),
        tx(d(2027, 1, 29), 'Fake Shop', 120),
        tx(d(2027, 1, 30), 'Fake Other', -300),
      ];
      final now = d(2027, 2, 1);
      expect(on(now, txns, budgetFetchRange(pay, now)).spent, 180);
    });

    test('a purchase refunded last period is not refunded again', () {
      final txns = [
        ...withReturn(d(2027, 1, 20)),
        tx(d(2027, 1, 22), 'Fake Shop', 100),
      ];
      final now = d(2027, 2, 1);
      expect(on(now, txns, budgetFetchRange(pay, now)).spent, 150);
    });

    test('tomorrow\'s figure, if nothing more is spent', () {
      final now = d(2027, 2, 22);
      SafeToSpend at(DateTime now, int pounds) => computeSafeToSpend(
          pay, [paid(d(2027, 1, 28)), tx(d(2027, 2, 1), 'Fake Shop', -1900)],
          now, balance: LastBalance(pence: pounds * 100, at: now.toUtc()));
      for (final pounds in [500, 30]) {
        final s = at(now, pounds);
        for (int i = 0; i < 4; i++) {
          final day = addDays(now, i);
          expect(s.safeToSpendOn(day), at(day, pounds).safeToSpendToday);
        }
        expect(s.safeToSpendOn(d(2027, 2, 25)), pounds == 30 ? 30 : 100);
        // Payday, and yesterday.
        expect(s.safeToSpendOn(d(2027, 2, 26)), isNull);
        expect(s.safeToSpendOn(d(2027, 2, 21)), isNull);
      }
    });
  });

  // Rent leaves on the working day it's due or the next, as in real life.
  // Whatever the payday, the money left for everything else must not change
  // when a bill leaves, or be out by a month's rent around payday.
  group('every day of a year adds up', () {
    final rules = {
      '28th': pay,
      '1st': pay.copyWith(dayOfMonth: 1),
      '15th': pay.copyWith(dayOfMonth: 15),
      'last working day': pay.copyWith(rule: PaydayRule.lastWorkingDay),
      'every 4 weeks': pay.copyWith(
          rule: PaydayRule.fourWeekly, anchorDate: d(2026, 6, 5)),
    };
    for (final rule in rules.entries) {
      for (final listed in [true, false]) {
        test('paid ${rule.key}, rent ${listed ? 'listed' : 'spotted'}', () {
          final s = rule.value;
          for (final day in [1, 14, 28, 31]) {
            final bill = rent(day: day);
            final dues =
                occurrences(bill, DateRange(d(2026, 6, 1), d(2028, 1, 1)));
            for (DateTime now = d(2026, 12, 1);
                now.isBefore(d(2027, 11, 20));
                now = addDays(now, 3)) {
              final gone = [
                for (final due in dues)
                  if (!workingDayOnOrAfter(due).isAfter(now))
                    workingDayOnOrAfter(due)
              ];
              final txns = [
                for (final at in gone) tx(at, 'Fake Landlord', -800)
              ];
              final period = budgetPayPeriod(s, txns, now);
              final f = Forecast(s, const [], 0, [
                for (final at in gone)
                  Entry(at, 'Fake Landlord', 'Bills', -80000, source: 'bills')
              ], FoodRules({}), now.add(const Duration(hours: 12)), {},
                  payPeriod: period,
                  listed: BillPlan([if (listed) bill], txns, period, now));
              // Pay, plus what last period kept for rent due on a weekend
              // just before payday, less rent that has left.
              int count(bool Function(DateTime due) test) =>
                  dues.where(test).length * 80000;
              final kept = count((x) =>
                  x.isBefore(period.start) &&
                  !workingDayOnOrAfter(x).isBefore(period.start));
              final balance = 200000 +
                  kept -
                  count((x) =>
                      gone.contains(workingDayOnOrAfter(x)) &&
                      period.contains(workingDayOnOrAfter(x)));
              final safe = computeSafeToSpend(s, txns, now,
                  heldPence: f.extraHeld,
                  balance: LastBalance(
                      pence: balance,
                      at: now.add(const Duration(hours: 12)).toUtc(),
                      carried: f.carried,
                      billsToday: f.paidToday));
              final want = 200000 - count(period.contains);
              final why = 'rent on $day, $now';
              final planned = f.current.savings;
              expect((safe.remaining * 100).round() + planned, want,
                  reason: why);
              expect((safe.balance! * 100).round() + planned, want,
                  reason: why);
              expect(safe.spentToday, 0, reason: why);
            }
          }
        });
      }
    }
  });

  test('rent carried over payday is only planned for once', () {
    // Regression: rent due Sunday left on payday, and the new plan took off
    // both that one and the next, so it said to save nothing.
    final s = pay.copyWith(dayOfMonth: 15);
    final now = d(2027, 2, 15);
    final bill = Bill(
        id: 'r', name: 'Rent', pence: 80000, keyword: 'landlord', day: 14);
    final period = budgetPayPeriod(s, const [], now);
    final f = Forecast(s, const [], 0, const [], FoodRules({}), now, {},
        payPeriod: period, listed: BillPlan([bill], const [], period, now));
    if (f.carried == 0) fail('not carried: $period');
    expect(f.current.bills, 80000);
  });

  group('not too little', () {
    test('a weekly shop at a steady price is not a monthly bill', () {
      List<Entry> every(int days, String name, int pence) => [
            for (DateTime x = d(2026, 9, 1);
                x.isBefore(d(2027, 1, 29));
                x = addDays(x, days))
              Entry(x, name, 'Groceries', -pence, source: 'groceries')
          ];
      Forecast on(List<Entry> rows) => Forecast(
          pay, const [], 0, rows, FoodRules({}), d(2027, 1, 29), {});
      for (final shop in [
        every(7, 'Fake Grocer', 4000),
        every(1, 'Fake Cafe', 350)
      ]) {
        expect(on(shop).expecting, isEmpty);
        expect(on(shop).current.subscriptions, 0);
        expect(on(shop).current.everyday, greaterThan(9000));
      }
      // A subscription is still found among other things bought there.
      final f = on([
        for (int m = 9; m <= 13; m++)
          Entry(d(2026, m, 5), 'Fake Prime', 'Shopping', -899),
        Entry(d(2026, 12, 9), 'Fake Prime', 'Shopping', -2500),
        Entry(d(2026, 12, 19), 'Fake Prime', 'Shopping', -4200),
      ]);
      expect(f.current.subscriptions, 899);
    });

    test('a rent rise only counts from this pay period', () {
      final txns = [...rentSince(d(2026, 12, 20)), december];
      final now = d(2026, 12, 27);
      final from = d(2026, 12, 24);
      final up = rent().revised(rent(pounds: 1000), from);
      expect(left([up], txns, now), 1000);
      // January was still taken at the old amount.
      expect(
          left([up], [...txns, tx(d(2027, 1, 4), 'Fake Landlord', -800)],
              d(2027, 1, 5)),
          1200);
      // An unpaid month from before keeps the old amount.
      final missed = [
        for (final t in txns)
          if (!isSameDay(t.date, d(2026, 12, 1))) t
      ];
      expect(planOf([up], missed, now).unpaid.map((x) => x.pence),
          [80000, 100000]);
      // Correcting it again in the same period replaces the new amount.
      final again = up.revised(rent(pounds: 900), from);
      expect(again.past, hasLength(1));
      expect(left([again], txns, now), 1100);
      // So do a new date and a new landlord.
      final moved =
          rent().revised(rent(day: 20, payee: 'Newlet'), from);
      expect(left([moved], txns, now), 1200);
      expect(Bill.fromJson(moved.toJson())!.toJson(), moved.toJson());
    });

    test('a bill that varies is ticked off once it has done so before', () {
      final energy = Bill(
          id: 'e', name: 'Energy', pence: 10000, day: 10, keyword: 'voltco',
          added: d(2026, 6, 1));
      List<KerbTxn> taken(int from) => [
            for (int m = from; m <= 13; m++)
              tx(workingDayOnOrAfter(d(2026, m, 10)), 'Fake Voltco',
                  m.isEven ? -70 : -76)
          ];
      final now = d(2027, 1, 15);
      expect(left([energy], [december, ...taken(6)], now), 1924);
      // The first time, Kerb asks.
      final once = planOf([energy.copyWith(added: d(2027, 1, 1))],
          [december, ...taken(13)], now);
      expect(once.unpaidPence, 10000);
      expect(once.toCheck.single.maybe!.pence, -7600);
    });

    test('part of the rent does not tick it off, both halves do', () {
      final txns = [
        ...rentSince(d(2026, 12, 20)),
        december,
        tx(d(2027, 1, 4), 'Fake Landlord', -400)
      ];
      final now = d(2027, 1, 6);
      expect(planOf([rent()], txns, now).unpaidPence, 80000);
      expect(
          planOf([rent()],
              [...txns, tx(d(2027, 1, 5), 'Fake Landlord', -400)], now)
              .unpaidPence,
          0);
      // Nor does a month that's £120 short.
      expect(
          planOf([rent()], [
            ...rentSince(d(2026, 12, 20)),
            tx(d(2027, 1, 4), 'Fake Landlord', -680)
          ], now)
              .unpaidPence,
          80000);
    });

    test('rent due on payday weekend comes out of the pay held for it', () {
      // Due Sun 14 Feb, leaves on payday, Mon 15 Feb. Next due 14 March.
      const mid = PaydaySettings(dayOfMonth: 15, expectedIncome: 2000);
      final txns = [
        ...rentSince(d(2027, 2, 1), day: 14),
        paid(d(2027, 1, 15)),
        paid(d(2027, 2, 15))
      ];
      final taken = [...txns, tx(d(2027, 2, 15), 'Fake Landlord', -800)];
      final b = [rent(day: 14)];
      // The £800 held in January is still there on top of the new pay.
      expect(left(b, txns, d(2027, 2, 15), settings: mid, balance: 2800), 1200);
      expect(
          left(b, taken, d(2027, 2, 16), settings: mid, balance: 2000), 1200);
      // If it wasn't kept, or Kerb can't see the balance, it has to come out
      // of the new pay.
      expect(
          left(b, taken, d(2027, 2, 16), settings: mid, balance: 1200), 400);
      expect(left(b, taken, d(2027, 2, 16), settings: mid), 400);
    });

    test('bills due before the upgrade start as paid', () async {
      final store = InMemoryKerbStore();
      final old = [
        rent(payee: 'Wrong Name'),
        Bill(id: 'e', name: 'Energy', pence: 10000, day: 10, keyword: 'voltco'),
        const Bill(id: 'w', name: 'Water', pence: 3000, day: 22),
      ];
      await store.setJson(BillsStore.key, {
        'bills': [for (final b in old) b.toJson()..remove('added')]
      });
      final now = d(2026, 12, 20);
      final bills = await BillsStore(store).loadTracked(now);
      final txns = [
        paid(d(2026, 11, 27)),
        tx(d(2026, 12, 1), 'J Fake', -800),
        tx(d(2026, 12, 10), 'Fake Voltco', -70)
      ];
      expect(planOf(bills, txns, now).unpaid.map((x) => x.bill.id), ['w']);
      expect(left(bills, txns, now), 1100);
      // And they are chased from then on.
      final later = await BillsStore(store).loadTracked(d(2027, 1, 6));
      expect(
          planOf(later, [...txns, december], d(2027, 1, 6))
              .unpaid
              .map((x) => x.bill.id),
          ['w', 'rent', 'e', 'w']);
    });

    test('one yes teaches Kerb the payee and settles the earlier ones', () {
      final mum = Bill(
          id: 'm', name: 'Mum', pence: 5000, schedule: BillSchedule.weekly,
          anchor: d(2026, 11, 6), added: d(2026, 11, 1));
      final txns = [
        december,
        for (DateTime x = d(2026, 11, 6);
            x.isBefore(d(2027, 1, 10));
            x = addDays(x, 7))
          tx(workingDayOnOrAfter(x), 'A Person', -50)
      ];
      final now = d(2027, 1, 10);
      final before = planOf([mum], txns, now);
      expect(before.toCheck.single.maybe!.name, 'A Person');
      final after = planOf([mum.copyWith(keyword: 'A Person')], txns, now);
      expect(after.unpaid.map((x) => x.due),
          [d(2027, 1, 15), d(2027, 1, 22)]);
    });

    test('rent paid over a week early, or 11% more, is asked about', () {
      final now = d(2027, 1, 15);
      for (final t in [
        tx(d(2026, 12, 24), 'Fake Landlord', -800),
        tx(d(2027, 1, 4), 'Fake Landlord', -890)
      ]) {
        final plan =
            planOf([rent()], [...rentSince(d(2026, 12, 20)), december, t], now);
        expect(plan.unpaidPence, 80000);
        expect(plan.toCheck.single.maybe!.id, t.id);
      }
    });
  });
}
