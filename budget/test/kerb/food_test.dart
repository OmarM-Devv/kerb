import 'package:budget/kerb/caps/cap_alerts.dart';
import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'caps/cap_alerts_test.dart' show FakeNotifier;

class _BrokenNotifier implements CapAlertNotifier {
  @override
  Future<void> show(CapAlert alert, String title, String body) async =>
      throw StateError('no permission');
}

void main() {
  final rules = FoodRules({'fake cafe'});
  final now = DateTime(2026, 3, 29, 10);
  final start = DateTime(2026, 3, 1);
  Entry lunch(int day, int p) =>
      Entry(DateTime(2026, 3, day), 'Greggs', 'Other', -p);
  FoodWeek week(List<Entry> rows, {int limit = 2500}) =>
      FoodWeek(rows, rules, now, start, 7, limit);
  test('built-in names, tags and Monzo category survive ledger corrections',
      () {
    for (final name in [
      "McDonald's",
      "Uber *Eats",
      "SQ *Pret A Manger",
      "Fake Cafe #002",
      "Just Eat",
      "Greggs Ltd"
    ]) {
      expect(rules.matches(Entry(now, name, 'Other', -1)), isTrue);
    }
    for (final name in ["Uber Trip", "Pretend shop", "Fake Market"]) {
      expect(rules.matches(Entry(now, name, 'Other', -1)), isFalse);
    }
    final rows = [
      Entry(now, 'Fake Shop', 'Other', -105, source: 'eating_out'),
      lunch(29, 590),
      lunch(30, 100),
      lunch(28, 250)
    ];
    final f = week(rows);
    expect(f.spent, 695);
    expect(f.visits, 2);
    expect(f.last, 250);
    expect(f.baseline, 25000);
    expect(f.kept, 24055);
    expect(f.snapshot().keys,
        unorderedEquals(['start', 'day', 'cap', 'spent', 'brands', 'names', 'not']));
    expect(f.snapshot()['names'], containsAll(['fake shop', 'fake cafe']));
    expect(YearReview(rows, now, isFood: rules.matches).foodTotal, 945);
  });
  test('ways the same chains are spelt', () {
    for (final name in [
      'Caffè Nero', 'CAFFE NERO', "Pepe's Piri Piri", 'Pepes Piri Piri',
      'PizzaExpress', 'Pizza Express', "Morley's", 'Morleys', "Wendy's",
      'Wendys', "Papa John's", 'Costa', 'Costa Coffee', 'LEON', "Domino's Pizza",
    ]) {
      expect(FoodRules({}).matches(Entry(now, name, 'Other', -1)), isTrue,
          reason: name);
    }
    for (final name in [
      'Costa Cruises', 'Leon Fakename', 'Wendy Fakename', 'Great Eat Stores',
      'Eaton Fake', 'Just Eatonshire', 'Pretoria Fake', 'Uber', 'Tesco',
    ]) {
      expect(FoodRules({}).matches(Entry(now, name, 'Other', -1)), isFalse,
          reason: name);
    }
  });
  test("follows Monzo's Eating out, and his own changes", () {
    final rules = FoodRules({'tagged shop'}, eatingOut: {'fake kebabs'},
        notEatingOut: {'subway'});
    bool counts(String name, String? monzo, String pk) => rules
        .matches(Entry(now, name, 'x', -1, source: monzo, categoryId: pk));

    // Monzo has a category: the name doesn't matter.
    expect(counts('Fake Shop', 'eating_out', '1'), isTrue);
    expect(counts('Greggs', 'groceries', '2'), isFalse);
    expect(counts('Fake Kebabs', 'general', '3'), isFalse);
    expect(counts('Leon', 'transfers', 'own'), isFalse);
    expect(counts('Costa', 'category_0000fake', 'custom'), isFalse);
    // He moved the payment, either way, or tagged the merchant.
    expect(counts('Fake Shop', 'entertainment', '1'), isTrue);
    expect(counts('Fake Shop', 'eating_out', '2'), isFalse);
    expect(counts('Tagged Shop', 'groceries', '2'), isTrue);
    // A tap that Kerb put in Shopping before Monzo said what it was.
    expect(counts('Fake Shop', 'eating_out', '3'), isTrue);

    // No Monzo category yet: what's known about the merchant decides,
    // unless he filed it himself.
    expect(counts('Greggs', null, '3'), isTrue);
    expect(counts('Fake Kebabs', null, '3'), isTrue);
    expect(counts('Subway', null, '3'), isFalse);
    expect(counts('Fake Shop', null, '1'), isTrue);
    expect(counts('Greggs', null, '2'), isFalse);
    expect(counts('Fake Shop', null, '3'), isFalse);
  });
  test("the week's total is Monzo's total", () {
    Entry e(String name, String source, String pk, int pence) =>
        Entry(DateTime(2026, 3, 29, 9), name, 'x', -pence,
            source: source, categoryId: pk);
    final f = week([
      e('Greggs', 'eating_out', '1', 300),
      e('Fake Diner', 'eating_out', '1', 900),
      e('Subway', 'transport', '4', 250),
      e('Starbucks', 'gifts', '7', 2000),
    ]);
    expect((f.spent, f.visits), (1200, 2));
    expect(f.snapshot()['not'], ['subway', 'starbucks']);
  });
  test('refunds come off the order they were for', () {
    Entry e(int day, int pence, [String name = 'Deliveroo']) =>
        Entry(DateTime(2026, 3, day, 9), name, 'Other', pence);
    // Ordered on Saturday, refunded in the new week.
    var f = week([e(29, 2400), e(28, -2400), e(28, -900, 'Greggs')]);
    expect((f.spent, f.last, f.visits), (0, 900, 0));
    // Partly refunded; money back from elsewhere never counts.
    f = week([e(29, -2400), e(29, 500), e(29, 9900, 'Greggs')]);
    expect((f.spent, f.visits, f.monthSpent), (1900, 1, 1900));
    // An order of the same amount if there is one, else the latest first.
    f = week([e(20, -1000), e(22, -800), e(29, -800), e(29, 1000)]);
    expect((f.spent, f.last), (800, 800));
    f = week([e(22, -1000), e(29, -800), e(29, 900)]);
    expect((f.spent, f.last), (0, 900));
    expect(week([e(29, 1000), e(29, -800, 'Greggs')]).spent, 800);
    expect(week([e(14, -3000), e(16, 1000)]).streak, 4);
  });
  test('a tap at a shop Monzo calls eating out counts before it syncs', () {
    Entry e(int day, int pence, String name, [String? source]) =>
        Entry(DateTime(2026, 3, day, 9), name, 'Shopping', -pence,
            source: source, categoryId: '3');
    final f = week([
      e(29, 800, 'Fake Kebabs'),
      e(20, 700, 'Fake Kebabs', 'eating_out'),
      // Usually groceries: one meal deal doesn't make it eating out.
      e(29, 4000, 'Fake Market'),
      e(22, 300, 'Fake Market', 'eating_out'),
      e(16, 4000, 'Fake Market', 'groceries'),
      e(15, 4000, 'Fake Market', 'groceries'),
    ]);
    expect(f.spent, 800);
    expect(f.snapshot()['names'], contains('fake kebabs'));
    expect(f.snapshot()['names'], isNot(contains('fake market')));
    expect(f.rules.matches(e(30, 100, 'Fake Kebabs')), isTrue);
  });
  test('Sunday rollover, custom day, reminder and year boundaries', () {
    expect(Targets.fromJson(null).day, 7);
    expect(prepWeek(now, 7).key, '2026-03-29');
    expect(prepWeek(DateTime(2026, 1, 1), 2).key, '2025-12-30');
    expect(nextPrepReminder(DateTime(2026, 3, 29, 8), 7),
        DateTime(2026, 3, 29, 9));
    expect(nextPrepReminder(now, 7), DateTime(2026, 4, 5, 9));
    expect(nextPrepReminder(now, 1), DateTime(2026, 3, 30, 9));
  });
  test('only complete weeks since setup, no post-setup baseline drift', () {
    final f = week([
      lunch(0, 900),
      lunch(-31, 1100),
      lunch(14, 3000),
      lunch(20, 2500),
      lunch(29, 3200)
    ]);
    expect(f.baseline, 1000);
    expect(f.streak, 2);
    expect(f.status.state, CapState.over);
    expect(week([]).streak, 4);
    expect(week([lunch(29, 1)], limit: 0).status.state, CapState.over);
    expect(week([], limit: 0).status.state, CapState.ok);
    expect(Prep.fromJson(const Prep(1800, 7).toJson()).perMeal, 257);
  });
  test('80% and 100% once per food week without any category caps', () async {
    final data = InMemoryKerbData();
    final notifier = FakeNotifier();
    final alerts = CapAlertService(
        store: InMemoryKerbStore(),
        txns: data,
        categories: data,
        notifier: notifier);
    for (final n in [1999, 2000, 2010, 2500, 2510]) {
      await alerts.checkFood(week([lunch(29, n)]).status);
    }
    expect(
        notifier.titles, ['Eating out: 80% of cap used', 'Eating out cap reached']);
    await CapAlertService(
            store: InMemoryKerbStore(),
            txns: data,
            categories: data,
            notifier: _BrokenNotifier())
        .checkFood(week([lunch(29, 2500)]).status);
    await alerts.checkFood(
        FoodWeek([lunch(36, 2600)], rules, DateTime(2026, 4, 5), start, 7, 2500)
            .status);
    expect(notifier.titles, hasLength(3));
  });
}
