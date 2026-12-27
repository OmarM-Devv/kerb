// Fake names and amounts only.
import 'dart:convert';

import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/kerb/widgets/snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

/// Paid £2,000 on the 28th: 24 Dec 2026 to 27 Jan 2027.
const pay = PaydaySettings(expectedIncome: 2000);

Entry food(DateTime at, int pence) =>
    Entry(at, 'Fake Kebabs', 'Dining', -pence, categoryId: '1');
Entry shop(DateTime at, int pence) =>
    Entry(at, 'Fake Shop', 'Shopping', -pence, categoryId: '3');
KerbTxn txn(Entry e) => KerbTxn(
    id: '${e.when}${e.pence}',
    amount: e.pence / 100,
    date: e.when,
    categoryPk: e.categoryId,
    name: e.name);

void main() {
  Map<String, dynamic> build(DateTime now,
          {List<Entry> entries = const [],
          PaydaySettings? payday,
          List<Bill> bills = const [],
          LastBalance? balance,
          DateTime? started,
          Targets targets = const Targets()}) =>
      buildWidgetSnapshot(WidgetInputs(
          now: now,
          started: started ?? DateTime(2026, 11, 20),
          payday: payday,
          entries: entries.where((e) => !e.when.isAfter(now)).toList(),
          txns: [
            for (final e in entries)
              if (!e.when.isAfter(now)) txn(e)
          ],
          bills: bills,
          balance: balance,
          targets: targets));
  List<Map<String, dynamic>> days(Map<String, dynamic> s) =>
      (s['days'] as List).cast();
  Map<String, dynamic> day(Map<String, dynamic> s, String key) =>
      days(s).singleWhere((d) => d['day'] == key);

  test('nothing set up and no data: honest blanks, and valid JSON', () {
    final s = build(DateTime(2026, 6, 1, 10));
    expect(days(s), hasLength(14));
    expect(days(s).first['safe'], isNull);
    expect(days(s).first['nextBill'], isNull);
    expect(days(s).first['week'], {'spent': 0, 'cap': 2500, 'start': '2026-05-31', 'streak': 0});
    expect(days(s).first['month'], {
      'spent': 0,
      'label': 'Jun',
      'soFarLastMonth': null,
      'average': null
    });
    expect(days(s).first['months'], [
      {'label': 'Jun', 'total': 0}
    ]);
    expect(s['swap'], isNull);
    expect(jsonDecode(jsonEncode(s))['v'], 1);
    expect(s['generatedAt'], DateTime(2026, 6, 1, 10).toUtc().toIso8601String());
  });

  test('14 different days in a row, across a clock change and a leap day', () {
    for (final start in [
      DateTime(2026, 3, 20, 23, 59, 59), // BST starts 29 March
      DateTime(2026, 10, 18, 0, 30), // ends 25 October
      DateTime(2028, 2, 20, 12),
      DateTime(2026, 12, 25, 8),
    ]) {
      expect(days(build(start)).map((d) => d['day']),
          [for (int n = 0; n < 14; n++) isoDate(addDays(start, n))]);
    }
  });

  group('safe to spend', () {
    final now = DateTime(2027, 1, 20, 9);

    test('the same money over fewer days, then a new pay period', () {
      final s = build(now, payday: pay, entries: [
        shop(DateTime(2027, 1, 2), 120000),
      ]);
      // £800 left over 8 days.
      expect(day(s, '2027-01-20')['safe'],
          {'today': 10000, 'left': 80000, 'daysToPayday': 8, 'over': false});
      expect(day(s, '2027-01-23')['safe'],
          {'today': 16000, 'left': 80000, 'daysToPayday': 5, 'over': false});
      expect(day(s, '2027-01-27')['safe'],
          {'today': 80000, 'left': 80000, 'daysToPayday': 1, 'over': false});
      // Payday: £2,000 over 28 Jan to 25 Feb (the 28th is a Sunday).
      expect(day(s, '2027-01-28')['safe'], {
        'today': 200000 ~/ 29,
        'left': 200000,
        'daysToPayday': 29,
        'over': false
      });
    });

    test('over budget', () {
      final s = build(now, payday: pay, entries: [
        shop(DateTime(2027, 1, 2), 210000),
      ]);
      expect(day(s, '2027-01-20')['safe'],
          {'today': 0, 'left': -10000, 'daysToPayday': 8, 'over': true});
      expect(day(s, '2027-01-28')['safe']['over'], isFalse);
    });

    test('held to the bank balance until payday only', () {
      final s = build(now,
          payday: pay,
          balance: LastBalance(pence: 40000, at: now.toUtc()));
      expect(day(s, '2027-01-20')['safe']['left'], 40000);
      expect(day(s, '2027-01-27')['safe']['today'], 40000);
      expect(day(s, '2027-01-28')['safe']['left'], 200000);
    });

    final rent = Bill(
        id: 'rent',
        name: 'Rent',
        pence: 80000,
        day: 25,
        keyword: 'Landlord',
        added: DateTime(2026, 6, 1));

    // A food limit this high leaves nothing for Kerb to plan to save.
    const noSavings = Targets(food: 100000);

    test('rent due before payday is not held from the next pay too', () {
      final s = build(now,
          payday: pay, targets: noSavings, bills: [rent], entries: [
        for (int m = 6; m <= 12; m++)
          Entry(workingDayOnOrAfter(DateTime(2026, m, 25)), 'Fake Landlord',
              'Transfers', -80000, categoryId: 't')
      ]);
      // December's (left Tue 29 Dec) and January's both come out of £2,000.
      expect(day(s, '2027-01-24')['safe']['left'], 40000);
      expect(day(s, '2027-01-27')['safe']['left'], 40000);
      // Only February's from the new pay.
      expect(day(s, '2027-01-28')['safe']['left'], 120000);
    });

    test('rent that was already late stays held', () {
      final s = build(now, payday: pay, targets: noSavings, bills: [
        Bill(
            id: 'late',
            name: 'Rent',
            pence: 80000,
            day: 4,
            keyword: 'Landlord',
            added: DateTime(2027, 1, 1))
      ], entries: [
        shop(DateTime(2026, 12, 1), 1)
      ]);
      expect(day(s, '2027-01-20')['safe']['left'], 120000);
      expect(day(s, '2027-01-28')['safe']['left'], 40000);
    });

    test('next bill: moves on once due, and looks past payday', () {
      final s = build(now, payday: pay, bills: [
        rent,
        Bill(
            id: 'phone',
            name: 'Phone',
            pence: 1200,
            day: 30,
            added: DateTime(2026, 6, 1))
      ]);
      Object? bill(String d) => day(s, d)['nextBill'];
      expect(bill('2027-01-25'),
          {'name': 'Rent', 'amount': 80000, 'day': '2027-01-25'});
      expect(bill('2027-01-26'),
          {'name': 'Phone', 'amount': 1200, 'day': '2027-01-30'});
      // Sat 30 Jan, so it leaves on Mon 1 Feb.
      expect(bill('2027-02-01'),
          {'name': 'Phone', 'amount': 1200, 'day': '2027-01-30'});
      expect(bill('2027-02-02'),
          {'name': 'Rent', 'amount': 80000, 'day': '2027-02-25'});
    });

    test('the next bill shows without a payday set', () {
      final s = build(now, bills: [rent]);
      expect(days(s).first['nextBill']['day'], '2027-01-25');
    });
  });

  group('eating out', () {
    // A Friday. His week starts on Sunday 27 Dec.
    final now = DateTime(2027, 1, 1, 12);
    final entries = [
      shop(DateTime(2026, 9, 10), 500), // his first, so September is partial
      food(DateTime(2026, 9, 20), 9900),
      food(DateTime(2026, 10, 1), 3000),
      food(DateTime(2026, 10, 31, 23), 1000),
      food(DateTime(2026, 11, 1), 2000),
      food(DateTime(2026, 11, 30), 500),
      food(DateTime(2026, 12, 1), 700),
      food(DateTime(2026, 12, 14), 4000),
      food(DateTime(2026, 12, 28), 1250),
    ];

    test('week, month, and the same point last month', () {
      final s = build(now, entries: entries);
      expect(day(s, '2027-01-01')['week'],
          {'spent': 1250, 'cap': 2500, 'start': '2026-12-27', 'streak': 1});
      expect(day(s, '2027-01-02')['week']['spent'], 1250);
      // Sunday: a new week.
      expect(day(s, '2027-01-03')['week'],
          {'spent': 0, 'cap': 2500, 'start': '2027-01-03', 'streak': 2});
      expect(day(s, '2027-01-01')['month'], {
        'spent': 0,
        'label': 'Jan',
        'soFarLastMonth': 700,
        'average': (4000 + 2500 + 5950) / 3
      });
      expect(day(s, '2027-01-14')['month']['soFarLastMonth'], 4700);
      expect(day(s, '2027-01-01')['months'], [
        {'label': 'Oct', 'total': 4000},
        {'label': 'Nov', 'total': 2500},
        {'label': 'Dec', 'total': 5950},
        {'label': 'Jan', 'total': 0},
      ]);
    });

    test('a new month starts on the 1st without opening Kerb', () {
      final s = build(DateTime(2026, 12, 29), entries: entries);
      expect(day(s, '2026-12-31')['month']['spent'], 5950);
      expect(day(s, '2026-12-31')['month']['soFarLastMonth'], 2500);
      expect(day(s, '2027-01-01')['month']['spent'], 0);
      expect(day(s, '2027-01-01')['months'].last, {'label': 'Jan', 'total': 0});
    });

    test('at most six months, and the end of a longer month', () {
      final all = [
        for (int m = 1; m <= 12; m++) food(DateTime(2026, m, 1), m * 100),
      ];
      final s = build(DateTime(2026, 12, 31), entries: all);
      expect(days(s).first['months'], [
        for (int m = 7; m <= 12; m++)
          {
            'label': ['Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][m - 7],
            'total': m * 100
          }
      ]);
      expect(days(s).first['month']['average'], 900);
      expect(days(s).first['month']['soFarLastMonth'], 1100);
    });

    test('swap: two months to the day, and what his limit would have kept', () {
      final s = build(DateTime(2026, 12, 14, 20), entries: [
        shop(DateTime(2026, 9, 1), 100),
        food(DateTime(2026, 10, 13, 23, 59), 70000), // the day before
        food(DateTime(2026, 10, 14), 20000),
        food(DateTime(2026, 11, 20), 20000),
        food(DateTime(2026, 12, 14, 19), 5000),
      ]);
      // 62 days at £25 a week is £221.43.
      expect(s['swap']['spent'], 45000);
      expect(s['swap']['label'], 'since 14 Oct');
      expect(s['swap']['couldHaveKept'], 45000 - 22143);
      expect(s['swap']['limitLabel'], 'at £25 a week');
      expect(s['swap']['ideas'], isNotEmpty);
    });

    test('swap: under his limit, or not two months of history yet', () {
      final under = build(DateTime(2026, 12, 14, 20), entries: [
        shop(DateTime(2026, 9, 1), 100),
        food(DateTime(2026, 11, 20), 20000),
      ]);
      expect(under['swap']['couldHaveKept'], isNull);
      expect(under['swap']['spent'], 20000);

      final short = build(DateTime(2026, 12, 14, 20), entries: [
        shop(DateTime(2026, 12, 8), 100),
        food(DateTime(2026, 12, 9), 4000),
      ]);
      expect(short['swap']['label'], 'since 8 Dec');
      expect(short['swap']['couldHaveKept'], 1500); // a week at £25

      expect(
          build(DateTime(2026, 12, 14), entries: [
            shop(DateTime(2026, 9, 1), 100),
          ])['swap'],
          isNull);
    });

    test('swap at the end of a longer month', () {
      final s = build(DateTime(2027, 4, 30, 9), entries: [
        shop(DateTime(2026, 9, 1), 100),
        food(DateTime(2027, 2, 27), 90000),
        food(DateTime(2027, 2, 28), 1000),
      ]);
      expect(s['swap']['label'], 'since 28 Feb');
      expect(s['swap']['spent'], 1000);
    });
  });
}
