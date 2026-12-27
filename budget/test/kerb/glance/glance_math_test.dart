import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/glance/glance_math.dart';
import 'package:budget/kerb/glance/glance_model.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:flutter_test/flutter_test.dart';

// All names and amounts are made up.
void main() {
  final FoodRules rules = FoodRules({'fake cafe'});
  // Day 5 of a 30 day period, after a 28 day one.
  final DateRange period = DateRange(DateTime(2026, 6, 1), DateTime(2026, 7, 1));
  final DateRange previous =
      DateRange(DateTime(2026, 5, 4), DateTime(2026, 6, 1));
  final DateTime now = DateTime(2026, 6, 5, 20);

  Entry e(DateTime when, String name, String id, int pence, {String? source}) =>
      Entry(when, name, 'Any', pence, categoryId: id, source: source);
  DateTime june(int day, [int hour = 12, int minute = 0]) =>
      DateTime(2026, 6, day, hour, minute);

  GlanceData run(List<Entry> entries,
          {Map<String, dynamic> choices = const {},
          DateRange? current,
          DateRange? last,
          DateTime? at}) =>
      computeGlance(
          entries: entries,
          choices: choices,
          rules: rules,
          period: current ?? period,
          previousPeriod: last ?? previous,
          now: at ?? now);

  group('kindOf', () {
    test('category defaults, with everything else unsorted', () {
      final Map<String, Choice?> expected = {
        '1': Choice.want, // Eating out
        '2': Choice.need, // Groceries
        '3': Choice.want, // Shopping
        '4': Choice.need, // Transport
        '5': Choice.want, // Entertainment
        '6': Choice.need, // Bills
        '7': Choice.want, // Gifts
        '8': Choice.want, // Personal care
        '9': Choice.need, // Expenses
        '10': Choice.want, // Holidays
        'transfers-or-custom-pk': null,
        '': null,
      };
      expected.forEach((id, kind) => expect(
          kindOf(e(now, 'Fake Shop', id, -2000), const {}, rules), kind,
          reason: 'category $id'));
    });
    test('saved choice, then eating out, then category', () {
      final Entry greggs = e(now, 'Greggs', '2', -1);
      expect(kindOf(greggs, const {}, rules), Choice.want);
      expect(kindOf(greggs, const {'greggs': 'need'}, rules), Choice.need);
      expect(kindOf(greggs, const {'greggs': 'waste'}, rules), Choice.waste);
      expect(kindOf(greggs, const {'greggs': 'nonsense'}, rules), Choice.want);
      expect(kindOf(greggs, const {'greggs': 7}, rules), Choice.want);
      expect(kindOf(e(now, 'Fake Cafe 12', '3', -1), const {}, rules),
          Choice.want);
      // No usable name: a choice saved under '' must not catch everything.
      expect(kindOf(e(now, '123', '2', -1), const {'': 'want'}, rules),
          Choice.need);
    });
  });

  group('sorted without asking', () {
    Choice? kind(String name, int pence, {String id = 'x', String? source}) =>
        kindOf(e(now, name, id, -pence, source: source), const {}, rules);

    test('names settle what the category does not', () {
      expect(kind('Fake Lettings Ltd', 90000), Choice.need);
      expect(kind("Sainsbury's", 6000, id: '3'), Choice.need);
      expect(kind('Amazon.co.uk', 6000, id: '3', source: 'general'),
          Choice.want);
      // Whole words only, and a clear category wins.
      expect(kind('Fake Currents', 90000), isNull);
      expect(kind('Boots', 6000, id: '1'), Choice.want);
    });

    test('only a large payment Kerb cannot place is left to ask about', () {
      expect(kind('Fake Person', askFromPence - 1), Choice.want);
      expect(kind('Fake Person', askFromPence), isNull);
      expect(kind('Fake Shop', 90000, id: '3'), Choice.want);
      expect(kind('Fake Shop', 90000, id: '3', source: 'shopping'),
          Choice.want);
      expect(kind('Fake Shop', 90000, id: '3', source: 'general'), isNull);
    });

    test("Monzo's other categories, by name", () {
      Entry of(String category, int pence, {String? source}) =>
          Entry(now, 'Fake Payee', category, -pence,
              categoryId: 'pk of $category', source: source);
      Choice? sort(Entry e) => kindOf(e, const {}, rules);
      expect(sort(of('Finances', 9000)), Choice.need);
      expect(sort(of('Family', 9000)), Choice.need);
      expect(sort(of('Charity', 9000)), Choice.want);
      expect(sort(of('General', 9000, source: 'general')), isNull);
      expect(sort(of('Cash', 9000, source: 'cash')), isNull);
      // Before past payments are moved out of Shopping.
      expect(kind('Fake Payee', 9000, id: '3', source: 'finances'),
          Choice.need);
    });

    test('money moved is not spending, unless it is rent or he says so', () {
      Entry moved(String name, int pence, [String category = 'Transfers']) =>
          Entry(june(1), name, category, pence, categoryId: 'pk');
      final List<Entry> rows = [
        moved('Fake Friend', -9000),
        moved('Fake Friend', -500),
        moved('Fake Pot', -7000, 'Savings'),
        moved('Fake Landlord', -65000),
        moved('Fake Mate', -4000),
      ];
      final GlanceData g = run(rows, choices: const {'fake mate': 'want'});
      expect([g.needPence, g.wantPence, g.unsortedPence], [65000, 4000, 0]);
      expect(g.askAbout, isNull);
    });

    test('listed bills and monthly payments are needs; his answer still wins',
        () {
      final List<Entry> rows = [
        for (int m = 3; m <= 6; m++) ...[
          e(DateTime(2026, m, 1), 'Fake Person', 'x', -70000),
          e(DateTime(2026, m, 3), 'Fake Flatmate', 'x', -4000),
        ],
        e(june(2), 'Fake Stranger', 'x', -30000),
      ];
      Sorter sorter([Map<String, dynamic> choices = const {}]) =>
          Sorter(rows, choices, rules, bills: const [
            Bill(id: 'r', name: 'Home', pence: 70000, keyword: 'Fake Person')
          ]);
      Choice? of(String name, [Sorter? s]) =>
          (s ?? sorter()).kind(rows.lastWhere((r) => r.name == name));
      expect(of('Fake Person'), Choice.need);
      expect(of('Fake Flatmate'), Choice.need);
      expect(of('Fake Stranger'), isNull);
      final Sorter his = sorter({'fake flatmate': 'want'});
      expect(of('Fake Flatmate', his), Choice.want);
      expect(his.guessed(rows[1]), isFalse);
      expect(his.guessed(rows[0]), isTrue);
      // Asking twice gives the same answer.
      expect(of('Fake Person', his), of('Fake Person', his));
    });

    test('a skipped merchant is not asked about, but still counts', () {
      final GlanceData g = computeGlance(
          entries: [
            e(june(1), 'Fake Person', 'x', -40000),
            e(june(1), 'Fake Friend', 'x', -3000)
          ],
          choices: const {},
          rules: rules,
          period: period,
          previousPeriod: previous,
          now: now,
          skipped: const {'fake person'});
      expect(g.askAbout!.key, 'fake friend');
      expect(g.unsortedPence, 43000);
    });
  });

  group('computeGlance', () {
    test('no data', () {
      final GlanceData g = run([]);
      expect(g.hasData, isFalse);
      expect([g.wantTodayPence, g.needPence, g.wantPence, g.unsortedPence],
          [0, 0, 0, 0]);
      expect(g.wantAtSamePointLastPeriodPence, isNull);
      expect(g.topWants, isEmpty);
      expect(g.askAbout, isNull);
      expect(g.period, period);
    });

    test('splits, counts waste as want, ranks, and asks about one merchant',
        () {
      final GlanceData g = run([
        e(june(5), 'Greggs', '1', -350),
        e(june(3), 'Fake Cinema', '5', -1200),
        e(june(2), 'Greggs', '1', -400),
        e(june(2), 'Fake Lottery', '3', -200),
        e(june(2), 'Fake Market', '2', -2500),
        e(june(1), 'Fake Person', 'transfers-pk', -40000),
        e(june(1), 'Fake Bits', 'transfers-pk', -2999),
      ], choices: const {
        'fake lottery': 'waste'
      });
      expect(g.hasData, isTrue);
      expect(g.needPence, 2500);
      expect(g.wantPence, 2150);
      expect(g.unsortedPence, 42999);
      expect(g.spentPence, 47649);
      expect(g.wantTodayPence, 350);
      expect(g.topWants.map((m) => (m.key, m.total)),
          [('fake cinema', 1200), ('greggs', 750), ('fake lottery', 200)]);
      expect(g.topWants[1].visits, hasLength(2));
      expect(g.topWants[1].average, 375);
      expect(g.askAbout!.key, 'fake person');
    });

    test('never asks about a merchant without a usable name', () {
      final GlanceData g = run([
        e(june(1), 'Unnamed', 'x', -9000),
        e(june(1), '123', 'x', -8000),
        e(june(1), 'Fake Bits', 'x', -2005),
      ]);
      expect(g.unsortedPence, 19005);
      expect(g.askAbout!.key, 'fake bits');
    });

    test('a choice for a merchant no longer in the ledger changes nothing', () {
      final List<Entry> rows = [e(june(1), 'Fake Bits', 'deleted-pk', -5000)];
      final GlanceData g = run(rows, choices: const {'gone shop': 'want'});
      expect(g.wantPence, 0);
      expect(g.unsortedPence, 5000);
    });

    test('income is neither spending nor a refund', () {
      final GlanceData g = run([
        e(june(1), 'Fake Market', '11', 100000),
        e(june(1), 'Fake Market', 'custom', 100000, source: 'income'),
        e(june(1), 'Fake Payer', '11', -300),
        e(june(2), 'Fake Market', '2', -700),
      ]);
      expect(g.needPence, 700);
      expect(g.spentPence, 700);
      expect(run([e(june(1), 'Fake Payer', '11', 100000)]).hasData, isFalse);
    });

    test('refunds come off their merchant only, never below zero', () {
      final GlanceData g = run([
        e(june(1), 'Fake Cinema', '5', -1000),
        e(june(2), 'Fake Cinema', '5', 300),
        e(june(1), 'Fake Games', '5', -500),
        e(june(5), 'Fake Games', '5', 5000),
      ]);
      expect(g.wantPence, 700);
      expect(g.topWants.map((m) => m.total), [700]);
      expect(g.wantTodayPence, 0);
      expect(run([
        e(june(1), 'Fake Games', '5', -500),
        e(june(2), 'Fake Games', '5', 500)
      ]).hasData, isTrue);
    });

    test('a refund filed elsewhere still comes off the merchant', () {
      final GlanceData g = run([
        e(june(1), 'Fake Mall', '5', -1000),
        e(june(1), 'Fake Mall', '2', -400),
        e(june(2), 'Fake Mall', '3', 1100),
      ]);
      expect(g.wantPence, 0);
      expect(g.needPence, 300);
      final GlanceData own = run([
        e(june(1), 'Fake Mall', '5', -1000),
        e(june(1), 'Fake Mall', '2', -400),
        e(june(2), 'Fake Mall', '2', 100),
      ]);
      expect([own.wantPence, own.needPence], [1000, 300]);
    });

    test('midnight on payday belongs to the new period', () {
      final GlanceData g = run([
        e(DateTime(2026, 6, 1), 'Fake Cinema', '5', -100),
        e(DateTime(2026, 5, 31, 23, 59, 59), 'Fake Cinema', '5', -1),
        e(DateTime(2026, 5, 4), 'Fake Cinema', '5', -20),
        e(DateTime(2026, 5, 3, 23, 59, 59), 'Fake Cinema', '5', -3),
      ], at: DateTime(2026, 6, 1, 0, 1));
      expect(g.wantPence, 100);
      expect(g.wantTodayPence, 100);
      expect(g.wantAtSamePointLastPeriodPence, 20);
    });

    test('day 5 is compared with all of day 5, and no further', () {
      final GlanceData g = run([
        e(DateTime(2026, 5, 8, 23, 59), 'Fake Cinema', '5', -70),
        e(DateTime(2026, 5, 8), 'Fake Market', '2', -5000),
        e(DateTime(2026, 5, 9), 'Fake Cinema', '5', -900),
      ]);
      expect(g.wantAtSamePointLastPeriodPence, 70);
      expect(g.hasData, isFalse);
    });

    test('last period: null without a ledger, zero without wants', () {
      expect(run([e(june(1), 'Greggs', '1', -1)])
          .wantAtSamePointLastPeriodPence, isNull);
      // The ledger only began later in the last period.
      expect(run([e(DateTime(2026, 5, 20), 'Greggs', '1', -1)])
          .wantAtSamePointLastPeriodPence, isNull);
      expect(run([e(DateTime(2026, 5, 4), 'Fake Pay', '11', 90000)])
          .wantAtSamePointLastPeriodPence, 0);
    });

    test('a longer period compares with the whole of a shorter one', () {
      final GlanceData g = run([
        e(DateTime(2026, 5, 31), 'Greggs', '1', -40),
        e(DateTime(2026, 5, 4), 'Greggs', '1', -2),
        e(june(1), 'Greggs', '1', -100),
      ], at: june(30));
      expect(g.wantAtSamePointLastPeriodPence, 42);
      expect(g.wantPence, 100);
    });

    test('entries still to come are left out', () {
      final GlanceData g = run([
        e(june(5, 20, 1), 'Greggs', '1', -1),
        e(june(6), 'Greggs', '1', -2),
        e(june(5, 20), 'Greggs', '1', -4),
      ]);
      expect([g.wantPence, g.wantTodayPence], [4, 4]);
    });

    test('a period that has ended or not begun', () {
      final List<Entry> rows = [e(june(2), 'Greggs', '1', -9)];
      final GlanceData over = run(rows, at: DateTime(2026, 7, 2));
      expect([over.wantPence, over.wantTodayPence], [9, 0]);
      final GlanceData early = run(rows, at: DateTime(2026, 5, 20));
      expect(early.hasData, isFalse);
      expect(early.wantAtSamePointLastPeriodPence, isNull);
    });

    // Only bites with TZ=Europe/London, so run it that way too.
    test('clocks going forward and back do not move a day', () {
      for (final (DateTime start, DateTime lastStart, DateTime at) in [
        (DateTime(2026, 3, 27), DateTime(2026, 2, 27), DateTime(2026, 3, 31)),
        (DateTime(2026, 10, 23), DateTime(2026, 9, 25), DateTime(2026, 10, 27)),
        // The clocks change inside the earlier period instead.
        (DateTime(2026, 4, 24), DateTime(2026, 3, 27), DateTime(2026, 4, 28)),
      ]) {
        final GlanceData g = run([
          e(at, 'Greggs', '1', -1),
          e(addDays(at, -1), 'Greggs', '1', -10),
          e(start, 'Greggs', '1', -100),
          e(addDays(start, -1), 'Greggs', '1', -1000),
          e(lastStart, 'Greggs', '1', -5),
          e(addDays(lastStart, 4), 'Greggs', '1', -50),
          e(addDays(lastStart, 5), 'Greggs', '1', -500),
        ],
            current: DateRange(start, addDays(start, 28)),
            last: DateRange(lastStart, start),
            at: at);
        expect(g.wantPence, 111, reason: '$start');
        expect(g.wantTodayPence, 1, reason: '$start');
        expect(g.wantAtSamePointLastPeriodPence, 55, reason: '$start');
      }
    });

    test('UTC times count on their local day', () {
      final DateTime localMidnight = DateTime(2026, 6, 5);
      final GlanceData g =
          run([e(localMidnight.toUtc(), 'Greggs', '1', -6)], at: now.toUtc());
      expect(g.wantTodayPence, 6);
    });

    test('pence add up exactly', () {
      final GlanceData g = run([
        for (int i = 0; i < 1000; i++) e(june(1), 'Greggs', '1', -10),
        e(june(1), 'Greggs', '1', -29),
      ]);
      expect(g.wantPence, 10029);
    });
  });

  group('glancePeriods', () {
    const PaydaySettings payday =
        PaydaySettings(expectedIncome: 1000, dayOfMonth: 24);
    KerbTxn pay(DateTime d) => KerbTxn(
        id: isoDate(d),
        amount: 1000,
        date: d,
        categoryPk: '11',
        incomeCategory: true);

    test('calendar months until payday is set', () {
      for (final PaydaySettings? s in [
        null,
        const PaydaySettings(rule: PaydayRule.fourWeekly)
      ]) {
        final p = glancePeriods(s, const [], DateTime(2026, 1, 31));
        expect(p.period, DateRange(DateTime(2026, 1), DateTime(2026, 2)));
        expect(p.previous, DateRange(DateTime(2025, 12), DateTime(2026, 1)));
      }
    });

    test('pay on schedule', () {
      final p = glancePeriods(payday, const [], DateTime(2026, 7, 1));
      expect(p.period, currentPayPeriod(payday, DateTime(2026, 7, 1)));
      expect(p.previous, DateRange(DateTime(2026, 5, 22), DateTime(2026, 6, 24)));
    });

    test('early pay starts this period and ends the last one', () {
      final List<KerbTxn> txns = [
        pay(DateTime(2026, 6, 19)),
        pay(DateTime(2026, 5, 18)),
      ];
      // Before, on and after the scheduled payday.
      for (final int day in [20, 24, 30]) {
        final DateTime at = DateTime(2026, 6, day);
        final p = glancePeriods(payday, txns, at);
        expect(p.period, budgetPayPeriod(payday, txns, at));
        expect(p.period, DateRange(DateTime(2026, 6, 19), DateTime(2026, 7, 24)));
        expect(p.previous,
            DateRange(DateTime(2026, 5, 18), DateTime(2026, 6, 19)));
        final DateRange fetch = glanceFetchRange(payday, at);
        expect(txns.every((t) => fetch.contains(t.date)), isTrue);
      }
    });

    test('periods meet, and the fetch range covers both, all year', () {
      for (final PaydaySettings s in [
        payday,
        const PaydaySettings(rule: PaydayRule.lastWorkingDay),
        PaydaySettings(
            rule: PaydayRule.fourWeekly, anchorDate: DateTime(2026, 1, 2)),
      ]) {
        for (int i = 0; i < 366; i++) {
          final DateTime at = addDays(DateTime(2026, 1, 1), i);
          final p = glancePeriods(s, const [], at);
          final DateRange fetch = glanceFetchRange(s, at);
          expect(p.period.contains(at), isTrue);
          expect(p.previous.end, p.period.start);
          expect(p.previous.lengthInDays, inInclusiveRange(24, 40));
          expect(fetch.contains(addDays(p.previous.start, -10)), isTrue);
          expect(fetch.contains(at), isTrue);
        }
      }
    });
  });
}
