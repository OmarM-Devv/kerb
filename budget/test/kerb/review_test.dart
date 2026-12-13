import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/review/statement.dart';
import 'package:flutter_test/flutter_test.dart';
import 'monzo/fake_monzo.dart';

const header = 'Transaction ID,Date,Time,Name,Category,Amount,Type,Currency';
const statement =
    '$header\r\nfake-1,02/01/2025,14:51:30,"Fake, Lunch",Eating Out,-3.91,Card payment,GBP\r\nfake-2,03/01/2025,07:12,Fake Work,Income,"1,100.00",Salary,GBP\r\nfake-3,03/01/2025,08:15,Fake Pot,General,-2,Pot transfer,GBP';

void main() {
  test('signed GBP, UK local time, quotes, skips pot moves', () {
    final rows = parseStatement('\ufeff$statement');
    expect(rows.map((e) => e.amountPence), [-391, 110000]);
    expect(rows.first.title, 'Fake, Lunch');
    expect(rows.first.category, 'eating_out');
    expect(rows.first.created.toLocal(), DateTime(2025, 1, 2, 14, 51, 30));
  });
  test('reject invalid exports before writes', () {
    for (final change in [
      ['GBP', 'USD'],
      ['02/01', '32/01'],
      ['fake-1', ''],
      ['-3.91', 'oops'],
      ['Transaction ID', 'Other']
    ]) {
      expect(
          () =>
              parseStatement(statement.replaceFirst(change.first, change.last)),
          throwsFormatException);
    }
  });
  test('repeat statement then API uses same ledger and does not skip history',
      () async {
    final rig = MonzoTestRig();
    final rows = parseStatement(statement);
    expect((await rig.sync.importStatement(rows)).inserted, 2);
    expect((await rig.sync.importStatement(rows)).inserted, 0);
    expect(rig.fake.requests, isEmpty);
    final state = await MonzoSyncState.load(rig.store);
    expect(state.lastTransactionAt, isNull);
    expect(state.lastSyncAt, isNull);
    await rig.fake.connect(rig.secrets);
    state.approvedAt = rig.fake.now;
    await state.save(rig.store);
    rig.fake.addTx(fakeTx('fake-1', DateTime.utc(2025, 1, 2, 14, 51), -390,
        merchant: 'Fake Lunch', category: 'eating_out'));
    await rig.sync.run();
    expect(rig.ledger.transactions, hasLength(2));
    final record = (await MonzoImportMap.load(rig.store)).records['fake-1']!;
    expect(record.sourceCategory, 'eating_out');
    expect(record.pence, -390);
    await rig.sync.importStatement(rows);
    expect(rig.ledger.transactions[record.pk]!.amount, -3.90);
  });
  test(
      'year across December with future and old rows excluded and decisions reapplied',
      () {
    final r = YearReview(
        [
          for (int i = 0; i < 14; i++)
            Entry(
                DateTime(2024, 2 + i, 2, 18), 'Fake Cafe $i', 'Shopping', -200,
                source: 'eating_out'),
          Entry(DateTime(2025, 1), 'Fake work', 'Pay', 6000),
          Entry(DateTime(2025, 1), 'Fake Store', 'Other', -500),
        ],
        DateTime(2025, 2, 27),
        choices: {'fake cafe': 'waste'});
    expect(r.months.first.start, DateTime(2024, 3));
    expect(r.totalIn - r.totalOut, 3100);
    expect(r.months[10].kept, 5300);
    expect(r.months[10].byCategory['Other'], 500);
    expect(r.categories['Shopping'], 2400);
    expect(r.waste, 2400);
    expect(r.foodTotal, 2400);
    expect(r.annualFood, 2400);
    expect(r.hours[18], 2400);
    expect(r.weekdays.reduce((a, b) => a + b), 2400);
    expect(r.merchants.first.average, 200);
    expect(r.merchants.first.visits, hasLength(12));
  });
  test('subscriptions need three similar monthly charges, ignoring one-offs',
      () {
    List<Entry> bills(int amount) => [
          Entry(DateTime(2024, 1, 31), 'Fake', 'Bills', -500),
          Entry(DateTime(2024, 2, 29), 'Fake', 'Bills', -510),
          Entry(DateTime(2024, 3, 1), 'Fake', 'Bills', -3200),
          Entry(DateTime(2024, 3, 31), 'Fake', 'Bills', amount)
        ];
    expect(rank(bills(-510)).single.subscription, hasLength(3));
    expect(rank(bills(-950)).single.subscription, isEmpty);
    expect(rank(bills(-510).skip(1)).single.subscription, isEmpty);
    expect(YearReview([], DateTime(2025)).annualFood, 0);
  });
}
