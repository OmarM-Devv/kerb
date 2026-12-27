import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/glance/glance_source.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/review/data.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:flutter_test/flutter_test.dart';

class _BrokenOnce extends InMemoryKerbData {
  bool broken = true;
  @override
  Future<List<KerbTxn>> getRange(DateRange range) async {
    if (broken) throw StateError('fake');
    return super.getRange(range);
  }
}

void main() {
  final DateTime now = DateTime(2026, 6, 20, 9);
  final FoodRules rules = FoodRules({});
  Entry shop(String name, int pence, [int day = 19]) =>
      Entry(DateTime(2026, 6, day), name, 'General', -pence, categoryId: 'x');

  late InMemoryKerbStore store;
  setUp(() => store = InMemoryKerbStore());
  GlanceMonitor monitor([KerbTxnSource? txns]) => GlanceMonitor(
      store: store, txns: txns ?? InMemoryKerbData(), clock: () => now);

  test('works before payday is set, on the calendar month', () async {
    final GlanceMonitor m = monitor();
    expect(m.value, isNull);
    await m.update([shop('Fake Bits', 5000, 2)], rules, now);
    expect(m.value!.period, DateRange(DateTime(2026, 6), DateTime(2026, 7)));
    expect(m.value!.unsortedPence, 5000);
  });

  test('uses the early-pay period', () async {
    await PaydayStore(store)
        .save(const PaydaySettings(expectedIncome: 1000, dayOfMonth: 24));
    final GlanceMonitor m = monitor(InMemoryKerbData(txns: [
      KerbTxn(
          id: 'pay',
          amount: 1000,
          date: DateTime(2026, 6, 19),
          categoryPk: '11',
          incomeCategory: true)
    ]));
    await m.update([shop('Fake Bits', 5000), shop('Fake Bits', 7000, 18)], rules, now);
    expect(m.value!.period.key, '2026-06-19');
    expect(m.value!.unsortedPence, 5000);
  });

  test('an answer is saved where Review reads it, and announced', () async {
    await store.setJson(choicesKey, {'other shop': 'need'});
    final GlanceMonitor m = monitor();
    await m.update([shop('Fake Bits', 5000), shop('Fake Toys', 2090)], rules, now);
    expect(m.value!.askAbout!.key, 'fake bits');
    final int before = kerbBudgetSettingsChanged.value;
    int told = 0;
    m.addListener(() => told++);
    await m.choose('fake bits', Choice.waste);
    expect(await store.getJson(choicesKey),
        {'other shop': 'need', 'fake bits': 'waste'});
    expect(kerbBudgetSettingsChanged.value, before + 1);
    expect(told, 1);
    expect(m.value!.wantPence, 5000);
    expect(m.value!.askAbout!.key, 'fake toys');
    await m.choose('fake bits', null);
    expect(await store.getJson(choicesKey), {'other shop': 'need'});
    expect(m.value!.wantPence, 0);
  });

  test('two quick answers are both kept, an empty key is ignored', () async {
    final GlanceMonitor m = monitor();
    await Future.wait([
      m.choose('fake bits', Choice.need),
      m.choose('', Choice.want),
      m.choose('fake toys', Choice.want),
    ]);
    expect(await store.getJson(choicesKey),
        {'fake bits': 'need', 'fake toys': 'want'});
    expect(m.value, isNull);
  });

  test('skip is remembered, and his listed bills count as needs', () async {
    final GlanceMonitor m = monitor();
    final List<Entry> rows = [
      shop('Fake Person', 90000),
      shop('Fake Bits', 5000),
      shop('Fake Toys', 3000)
    ];
    await BillsStore(store).put(Bill(
        id: 'r', name: 'Home', pence: 90000, day: 19, keyword: 'Fake Person',
        added: DateTime(2026)));
    await m.update(rows, rules, now);
    expect(m.value!.needPence, 90000);
    expect(m.value!.askAbout!.key, 'fake bits');
    await m.skip('fake bits');
    expect(m.value!.askAbout!.key, 'fake toys');
    final GlanceMonitor later = monitor();
    await later.update(rows, rules, now);
    expect(later.value!.askAbout!.key, 'fake toys');
    expect(later.sorter!.kind(rows.first), Choice.need);
  });

  test('one failure reaches the caller and does not block the next', () async {
    await PaydayStore(store).save(const PaydaySettings(expectedIncome: 1000));
    final _BrokenOnce txns = _BrokenOnce();
    final GlanceMonitor m = monitor(txns);
    await expectLater(m.update([], rules, now), throwsStateError);
    txns.broken = false;
    await m.update([], rules, now);
    expect(m.value!.hasData, isFalse);
  });
}
