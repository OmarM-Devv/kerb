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

  group('not too little', () {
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
