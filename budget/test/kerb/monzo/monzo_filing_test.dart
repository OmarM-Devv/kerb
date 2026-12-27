// Payments go in the category Monzo has them in, and follow later changes.

import 'package:budget/kerb/categorise/monzo_categories.dart';
import 'package:budget/kerb/monzo/monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/shortcuts/tap_log.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_monzo.dart';

void main() {
  late MonzoTestRig rig;
  late DateTime now;

  setUp(() async {
    rig = MonzoTestRig();
    now = rig.fake.now;
    await rig.fake.connect(rig.secrets);
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s.approvedAt = now.subtract(const Duration(minutes: 1));
    await s.save(rig.store);
  });

  void later(Duration d) => rig.fake.now = rig.fake.now.add(d);

  Future<LedgerTransaction> row(String id) async => rig.ledger.transactions[
      (await MonzoImportMap.load(rig.store)).records[id]!.pk]!;

  test("each category's total equals Monzo's", () async {
    int i = 0;
    for (final MonzoCategory c in monzoCategories) {
      if (c.code == 'savings') continue;
      i++;
      rig.fake.addTx(fakeTx('tx_$i', now.subtract(Duration(days: 1, hours: i)),
          c.income ? 150000 : -100 * i, merchant: 'Fake $i', category: c.code));
    }
    rig.fake.addTx(fakeTx('tx_refund', now.subtract(const Duration(hours: 3)),
        50, merchant: 'Fake 1', category: 'eating_out'));
    rig.fake.addTx(fakeTx('tx_own', now.subtract(const Duration(hours: 4)),
        -70, merchant: 'Fake Own', category: 'category_0000FAKE'));
    await rig.sync.run();
    final Map<String, int> kerb = {}, monzo = {};
    for (final LedgerTransaction t in rig.ledger.transactions.values) {
      kerb.update(t.categoryPk, (v) => v + t.pence, ifAbsent: () => t.pence);
    }
    for (final Map<String, dynamic> t in rig.fake.transactions) {
      monzo.update(monzoCategoryFor(t['category'] as String).pk,
          (v) => v + (t['amount'] as int), ifAbsent: () => t['amount'] as int);
    }
    expect(kerb, monzo);
    // Only as they were needed, and none named after an id.
    expect(rig.ledger.categoryNames.values, isNot(contains('Savings')));
    expect(rig.ledger.categoryNames.values.join(), isNot(contains('0000')));
  });

  test('a category changed later in Monzo follows, unless he set it in Kerb',
      () async {
    for (final String id in ['a', 'b', 'c']) {
      rig.fake.addTx(fakeTx('tx_$id', now.subtract(const Duration(days: 12)),
          -500, merchant: 'Fake $id', category: 'general'));
    }
    rig.fake.addTx(fakeTx('tx_new', now.subtract(const Duration(days: 1)),
        -100, merchant: 'Fake New', category: 'shopping'));
    await rig.sync.run();
    await rig.ledger.setCategory(
        (await row('tx_b')).pk, MonzoCategoryPk.gifts);
    rig.fake.txById('tx_a')!['category'] = 'eating_out';
    rig.fake.txById('tx_b')!['category'] = 'eating_out';
    rig.fake.txById('tx_c')!['category'] = 'savings';
    later(const Duration(hours: 7));
    await rig.sync.run();
    expect((await row('tx_a')).categoryPk, MonzoCategoryPk.eatingOut);
    expect((await row('tx_b')).categoryPk, MonzoCategoryPk.gifts);
    // Savings are not spending: Cashew's own "doesn't count" category.
    expect((await row('tx_c')).categoryPk, '0');

    // And back again, with the shop itself never learned.
    rig.fake.txById('tx_a')!['category'] = 'general';
    later(const Duration(hours: 7));
    await rig.sync.run();
    expect((await row('tx_a')).categoryPk, MonzoCategoryPk.general);
    expect(await rig.store.getJson('merchantCategories'), hasLength(1));
  });

  test('this month and last are only read again every few hours', () async {
    rig.fake.addTx(fakeTx('tx_1', now.subtract(const Duration(days: 1)), -100,
        merchant: 'Fake'));
    await rig.sync.run();
    later(const Duration(minutes: 11));
    rig.fake.requests.clear();
    await rig.sync.run();
    expect(rig.fake.requestsTo('/transactions'), hasLength(1));
  });

  test('out of Savings again in Monzo counts as spending again', () async {
    final DateTime at = now.subtract(const Duration(hours: 5));
    for (final String category in ['shopping', 'savings', 'shopping']) {
      rig.fake.transactions.removeWhere((t) => t['id'] == 'tx_s');
      rig.fake.addTx(fakeTx('tx_s', at, -8000,
          merchant: 'Fake Shop', category: category));
      await rig.sync.run();
      expect(
          rig.ledger.transactions.values.single.categoryPk,
          category == 'savings' ? '0' : MonzoCategoryPk.shopping,
          reason: category);
    }
  });

  test('pay that lands with a tap is never taken for it', () async {
    final DateTime at = now.subtract(const Duration(hours: 2));
    rig.ledger.addApplePay(LedgerTransaction(
        pk: 'tap', name: 'Fake Cafe', amount: -4, date: at, walletPk: 'w',
        categoryPk: MonzoCategoryPk.shopping));
    rig.fake.addTx(fakeTx('tx_pay', at.add(const Duration(seconds: 10)),
        150000, merchant: 'Fake Employer', category: 'income'));
    await rig.sync.run();
    expect(rig.ledger.transactions, hasLength(2));
    expect(rig.ledger.transactions['tap']!.amount, -4);
  });

  test("a tap's guess from last time isn't taken for his choice", () async {
    final DateTime at = now.subtract(const Duration(hours: 2));
    for (final String pk in ['left', 'moved']) {
      rig.ledger.addApplePay(LedgerTransaction(
          pk: pk, name: 'Fake $pk', amount: -4, date: at, walletPk: 'w',
          categoryPk: pk == 'left'
              ? MonzoCategoryPk.groceries
              : MonzoCategoryPk.entertainment));
      await TapLog.add(rig.store, pk, (
        pence: -400, merchant: 'Fake $pk', time: at
      ), guess: MonzoCategoryPk.groceries);
      rig.fake.addTx(fakeTx('tx_$pk', at.add(const Duration(seconds: 2)), -400,
          merchant: 'Fake $pk', category: 'shopping'));
    }
    await rig.sync.run();
    expect(rig.ledger.transactions['left']!.categoryPk,
        MonzoCategoryPk.shopping);
    expect(rig.ledger.transactions['moved']!.categoryPk,
        MonzoCategoryPk.entertainment);
  });

  test("a tap takes Monzo's category when it was only Kerb's guess", () async {
    final DateTime at = now.subtract(const Duration(hours: 2));
    for (final (String pk, String cat) in [
      ('guess', MonzoCategoryPk.shopping),
      ('his', MonzoCategoryPk.entertainment),
    ]) {
      rig.ledger.addApplePay(LedgerTransaction(
          pk: pk, name: 'Fake $pk', amount: -4, date: at, categoryPk: cat,
          walletPk: 'w'));
      rig.fake.addTx(fakeTx('tx_$pk', at.add(const Duration(seconds: 2)), -400,
          merchant: 'Fake $pk', category: 'groceries'));
    }
    await rig.sync.run();
    expect(rig.ledger.transactions['guess']!.categoryPk,
        MonzoCategoryPk.groceries);
    expect(rig.ledger.transactions['his']!.categoryPk,
        MonzoCategoryPk.entertainment);
    expect(await SyncReview.load(rig.store), isEmpty);
  });
}
