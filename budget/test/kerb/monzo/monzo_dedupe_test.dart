import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/monzo/monzo_dedupe.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_monzo.dart';

void main() {
  late MonzoTestRig rig;
  setUp(() async {
    rig = MonzoTestRig();
    await rig.fake.connect(rig.secrets);
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s.approvedAt = rig.fake.now.subtract(const Duration(minutes: 1));
    await s.save(rig.store);
  });

  DedupeEntry tap(double amount, DateTime time, String merchant) => DedupeEntry(
      id: 'ap-new', amount: amount, time: time, merchant: merchant,
      source: 'applePay');

  test('late Apple Pay log matches an already-imported Monzo transaction',
      () async {
    final DateTime t = rig.fake.now.subtract(const Duration(hours: 2));
    rig.fake.addTx(fakeTx('tx_lunch', t, -875,
        merchant: 'Fake Noodle Bar', category: 'eating_out'));
    await rig.sync.run();

    expect(
        await monzoAlreadyHasMatch(
            tap(-8.75, t.subtract(const Duration(seconds: 20)), 'Fake Noodle Bar'),
            store: rig.store),
        isTrue);
    // Claimed: a second identical tap is a real second purchase.
    expect(
        await monzoAlreadyHasMatch(
            tap(-8.75, t.add(const Duration(minutes: 5)), 'Fake Noodle Bar'),
            store: rig.store),
        isFalse);
  });

  test('no match for different amount, merchant or far-away time', () async {
    final DateTime t = rig.fake.now.subtract(const Duration(hours: 2));
    rig.fake.addTx(fakeTx('tx_a', t, -500, merchant: 'Fake Bookshop'));
    await rig.sync.run();
    expect(await monzoAlreadyHasMatch(tap(-5.01, t, 'Fake Bookshop'),
        store: rig.store), isFalse);
    expect(await monzoAlreadyHasMatch(tap(-5.00, t, 'Totally Other Place'),
        store: rig.store), isFalse);
    expect(
        await monzoAlreadyHasMatch(
            tap(-5.00, t.subtract(const Duration(days: 3)), 'Fake Bookshop'),
            store: rig.store),
        isFalse);
    // claim: false only checks.
    expect(await monzoAlreadyHasMatch(tap(-5.00, t, 'Fake Bookshop'),
        store: rig.store, claim: false), isTrue);
    expect(await monzoAlreadyHasMatch(tap(-5.00, t, 'Fake Bookshop'),
        store: rig.store), isTrue);
  });

  test('a Monzo transaction already linked to Apple Pay does not match again',
      () async {
    final MonzoImportMap m = MonzoImportMap({
      'tx_linked': MonzoImportRecord(
        pk: 'ap-old',
        categoryPk: '1',
        pence: -320,
        created: rig.fake.now,
        merchant: 'Fake Coffee',
        linkedApplePay: true,
      ),
    });
    await m.save(rig.store);
    expect(
        await monzoMatchingTransactionPk(tap(-3.2, rig.fake.now, 'Fake Coffee'),
            store: rig.store),
        isNull);
  });
}
