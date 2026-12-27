import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/monzo/own_accounts.dart';
import 'package:budget/kerb/savings/saved_moves.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_monzo.dart';

void main() {
  late MonzoTestRig rig;
  late DateTime now;

  Future<void> approve({Duration ago = const Duration(minutes: 1)}) async {
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s.approvedAt = rig.fake.now.subtract(ago);
    await s.save(rig.store);
  }

  Future<MonzoImportMap> map() => MonzoImportMap.load(rig.store);

  setUp(() async {
    rig = MonzoTestRig();
    now = rig.fake.now;
    await rig.fake.connect(rig.secrets);
  });

  test('first sync pulls the full history from account creation, in pages',
      () async {
    await approve();
    for (int i = 0; i < 250; i++) {
      rig.fake.addTx(fakeTx('tx_${i.toString().padLeft(4, '0')}',
          DateTime.utc(2023, 2, 1).add(Duration(days: i * 3)), -(100 + i),
          merchant: 'Fake Shop $i', category: 'shopping'));
    }
    final MonzoSyncResult r = await rig.sync.run();
    expect(r.fullHistory, isTrue);
    expect(r.inserted, 250);
    expect(rig.ledger.transactions, hasLength(250));

    final reqs = rig.fake.requestsTo('/transactions');
    // Starts at account creation and walks forwards in windows small enough
    // for Monzo (it refuses more than ~1 year per call).
    expect(reqs[0].url.queryParameters['since'], '2023-01-15T09:00:00Z');
    expect(reqs[0].url.queryParameters['before'], '2023-02-14T09:00:00Z');
    expect(reqs.last.url.queryParameters.containsKey('before'), isFalse);

    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    expect(s.fullHistoryDone, isTrue);
    expect(s.importedCount, 250);
    expect(s.accountLabel, 'Current account (ending 0001)');
    expect(rig.ledger.wallets.values, ['Monzo']);
    expect(rig.ledger.transactions.values.every((t) => t.walletPk == s.walletPk),
        isTrue);

    // Amount in pounds with sign kept, title from merchant.
    final LedgerTransaction first =
        rig.ledger.transactions[(await map()).records['tx_0000']!.pk]!;
    expect(first.amount, -1.0);
    expect(first.name, 'Fake Shop 0');
    expect(first.categoryPk, CashewDefaultCategory.shopping);
  });

  test('then incremental with a 3-day overlap, no duplicates', () async {
    await approve();
    rig.fake.addTx(fakeTx('tx_a', now.subtract(const Duration(days: 10)), -500,
        merchant: 'Fake A'));
    await rig.sync.run();
    rig.fake.now = now.add(const Duration(hours: 2));
    rig.fake.addTx(fakeTx('tx_b', now.add(const Duration(hours: 1)), -600,
        merchant: 'Fake B'));
    rig.fake.requests.clear();
    final MonzoSyncResult r = await rig.sync.run();
    expect(r.fullHistory, isFalse);
    expect(r.inserted, 1);
    expect(rig.ledger.transactions, hasLength(2));
    final String since =
        rig.fake.requestsTo('/transactions').first.url.queryParameters['since']!;
    // Newest synced transaction (tx_a, 10 days ago) minus the 3-day overlap.
    expect(DateTime.parse(since),
        now.subtract(const Duration(days: 13)));
  });

  test('incremental since is clamped to the last 89 days', () async {
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s.approvedAt = now.subtract(const Duration(days: 300));
    s.fullHistoryDone = true;
    s.lastTransactionAt = now.subtract(const Duration(days: 200));
    await s.save(rig.store);
    await rig.sync.run();
    final String since =
        rig.fake.requestsTo('/transactions').first.url.queryParameters['since']!;
    expect(DateTime.parse(since), now.subtract(const Duration(days: 89)));
  });

  test('missed the 5-minute window: falls back to 89 days and flags partial',
      () async {
    await approve(ago: const Duration(minutes: 10));
    rig.fake.addTx(fakeTx('tx_x', now.subtract(const Duration(days: 5)), -100,
        merchant: 'Fake X'));
    final MonzoSyncResult r = await rig.sync.run();
    expect(r.partial, isTrue);
    expect(DateTime.parse(
            rig.fake.requestsTo('/transactions').first.url.queryParameters['since']!),
        now.subtract(const Duration(days: 89)));
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    expect(s.fullHistoryDone, isTrue);
    expect(s.fullHistoryPartial, isTrue);
  });

  test('full history refused by Monzo (403) falls back to 89 days', () async {
    await approve();
    rig.fake.rejectOlderThan90Days = true;
    rig.fake.addTx(fakeTx('tx_old', DateTime.utc(2024, 1, 1), -100,
        merchant: 'Fake Old'));
    rig.fake.addTx(fakeTx('tx_recent', now.subtract(const Duration(days: 3)),
        -200, merchant: 'Fake Recent'));
    final MonzoSyncResult r = await rig.sync.run();
    expect(r.partial, isTrue);
    expect(r.inserted, 1);
    expect((await map()).records.keys, ['tx_recent']);
  });

  test('notes money moved to pots and his own accounts, once each', () async {
    final DateTime pay = now.subtract(const Duration(days: 20));
    void pot(String id, int daysAgo, int pence, {String? decline}) =>
        rig.fake.addTx(fakeTx(id, now.subtract(Duration(days: daysAgo)), pence,
            scheme: 'uk_retail_pot',
            description: 'pot_FAKE1',
            declineReason: decline));
    Future<int> moved() async =>
        (await SavedMoves.load(rig.store)).between(pay, now);

    await approve();
    pot('tx_before', 30, -9000);
    pot('tx_in', 10, -5000);
    await rig.sync.run();
    expect(await moved(), 5000);

    // As after an upgrade: nothing noted yet, and the sync itself only looks
    // back three days, so Kerb reads the earlier ones once.
    await rig.store.setString(SavedMoves.key, null);
    pot('tx_back', 2, 1000);
    pot('tx_no', 1, -7000, decline: 'INSUFFICIENT_FUNDS');
    rig.fake.addTx(fakeTx('tx_shop', now.subtract(const Duration(days: 1)),
        -300, merchant: 'Fake Shop'));
    await rig.sync.run();
    expect(await moved(), 4000);
    rig.fake.requests.clear();
    await rig.sync.run();
    expect(rig.fake.requestsTo('/transactions'), hasLength(1));
    expect(await moved(), 4000);

    // His own account at another bank counts too.
    await OwnAccounts.savePayees(rig.store, ['Fake Bank']);
    rig.fake.addTx(fakeTx('tx_own', now.subtract(const Duration(hours: 5)),
        -2000, category: 'transfers', counterparty: {'name': 'Fake Bank'}));
    await rig.sync.run();
    expect(await moved(), 6000);
  });

  test('skips declines, pot transfers and moves between own accounts',
      () async {
    await approve();
    final DateTime t = now.subtract(const Duration(days: 2));
    rig.fake
      ..addTx(fakeTx('tx_declined', t, -5000,
          merchant: 'Fake Big Shop', declineReason: 'INSUFFICIENT_FUNDS'))
      ..addTx(fakeTx('tx_pot_meta', t, -2000,
          metadata: {'pot_id': 'pot_FAKE1'}, description: 'pot_FAKE1',
          category: 'savings'))
      ..addTx(fakeTx('tx_pot_scheme', t, 1500,
          scheme: 'uk_retail_pot', description: 'pot_FAKE1'))
      ..addTx(fakeTx('tx_savings', t, -300, category: 'savings'))
      ..addTx(fakeTx('tx_own_account', t, -10000,
          category: 'transfers', scheme: 'payport_faster_payments',
          counterparty: {'account_id': 'acc_FAKEJOINT', 'name': 'Joint'}))
      ..addTx(fakeTx('tx_own_user', t, 2500,
          category: 'transfers', counterparty: {'user_id': fakeUserId}))
      // These are imported:
      ..addTx(fakeTx('tx_card', t, -450, merchant: 'Fake Bakery',
          category: 'eating_out'))
      ..addTx(fakeTx('tx_dd', t, -3999, description: 'FAKE ENERGY DD',
          category: 'bills', scheme: 'bacs'))
      ..addTx(fakeTx('tx_fps_out', t, -2000, category: 'transfers',
          scheme: 'payport_faster_payments',
          counterparty: {'name': 'Fake Friend', 'user_id': 'user_OTHER'}))
      ..addTx(fakeTx('tx_salary', t, 150000, category: 'income',
          scheme: 'bacs', counterparty: {'name': 'Fake Employer Ltd'}));
    final MonzoSyncResult r = await rig.sync.run();
    expect(r.skipped, 6);
    expect(r.inserted, 4);
    final MonzoImportMap m = await map();
    expect(m.records.keys.toSet(),
        {'tx_card', 'tx_dd', 'tx_fps_out', 'tx_salary'});
    LedgerTransaction tx(String id) =>
        rig.ledger.transactions[m.records[id]!.pk]!;
    expect(tx('tx_card').categoryPk, CashewDefaultCategory.dining);
    expect(tx('tx_dd').name, 'FAKE ENERGY DD');
    expect(tx('tx_dd').categoryPk, CashewDefaultCategory.billsFees);
    expect(tx('tx_fps_out').name, 'Fake Friend');
    // A payment to a person is a transfer, not shopping.
    expect(rig.ledger.categoryNames[tx('tx_fps_out').categoryPk], 'Transfers');
    expect(tx('tx_salary').amount, 1500.0);
    expect(tx('tx_salary').categoryPk, CashewDefaultCategory.income);
  });

  test('settled amount change updates the existing app transaction', () async {
    await approve();
    rig.fake.addTx(fakeTx('tx_hotel', now.subtract(const Duration(days: 1)),
        -10000, merchant: 'Fake Hotel', category: 'holidays', settled: false));
    await rig.sync.run();
    final String pk = (await map()).records['tx_hotel']!.pk;
    expect(rig.ledger.transactions[pk]!.amount, -100.0);

    rig.fake.txById('tx_hotel')!
      ..['amount'] = -8550
      ..['settled'] = now.toIso8601String();
    rig.fake.now = now.add(const Duration(hours: 1));
    final MonzoSyncResult r = await rig.sync.run();
    expect(r.updated, 1);
    expect(r.inserted, 0);
    expect(rig.ledger.transactions, hasLength(1));
    expect(rig.ledger.transactions[pk]!.amount, -85.5);
    expect((await map()).records['tx_hotel']!.settled, isTrue);
  });

  test('old pending transactions outside the overlap are re-read by id',
      () async {
    await approve();
    rig.fake.addTx(fakeTx('tx_fuel', now.subtract(const Duration(days: 10)),
        -9900, merchant: 'Fake Fuel', settled: false));
    rig.fake.addTx(fakeTx('tx_recent', now.subtract(const Duration(days: 1)),
        -100, merchant: 'Fake Recent'));
    await rig.sync.run();
    rig.fake.txById('tx_fuel')!['amount'] = -4210;
    rig.fake.requests.clear();
    rig.fake.now = now.add(const Duration(hours: 1));
    final MonzoSyncResult r = await rig.sync.run();
    expect(rig.fake.requestsTo('/transactions/tx_fuel'), hasLength(1));
    expect(r.updated, 1);
    final String pk = (await map()).records['tx_fuel']!.pk;
    expect(rig.ledger.transactions[pk]!.amount, -42.1);
  });

  test('links to an existing Apple Pay log instead of inserting', () async {
    await approve();
    final DateTime tap = now.subtract(const Duration(hours: 5));
    rig.ledger.addApplePay(LedgerTransaction(
      pk: 'ap-1',
      name: 'Fake Coffee',
      amount: -3.2,
      date: tap,
      categoryPk: CashewDefaultCategory.dining,
      walletPk: 'wallet-cash',
    ));
    // Same amount, a few seconds later, noisy merchant descriptor.
    rig.fake.addTx(fakeTx('tx_coffee', tap.add(const Duration(seconds: 8)),
        -320, merchant: 'FAKE COFFEE #123 LONDON', category: 'eating_out'));
    // A second identical coffee later that day is a separate purchase.
    rig.fake.addTx(fakeTx('tx_coffee2', tap.add(const Duration(hours: 3)),
        -320, merchant: 'FAKE COFFEE #123 LONDON', category: 'eating_out'));
    final MonzoSyncResult r = await rig.sync.run();
    expect(r.linked, 1);
    expect(r.inserted, 1);
    expect(rig.ledger.transactions, hasLength(2));
    final MonzoImportMap m = await map();
    expect(m.records['tx_coffee']!.pk, 'ap-1');
    expect(m.records['tx_coffee']!.linkedApplePay, isTrue);
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    expect(rig.ledger.transactions['ap-1']!.walletPk, s.walletPk);
    expect(m.records['tx_coffee2']!.pk, isNot('ap-1'));
  });

  test('a tap Monzo took a different amount for is counted once, and asked '
      'about', () async {
    await approve();
    final DateTime tap = now.subtract(const Duration(hours: 5));
    rig.ledger.addApplePay(LedgerTransaction(
        pk: 'ap-2', name: 'Fake Fuel', amount: -1.0, date: tap,
        categoryPk: '4', walletPk: 'w'));
    rig.fake.addTx(fakeTx('tx_fuel', tap, -6000, merchant: 'Fake Fuel'));
    final MonzoSyncResult r = await rig.sync.run();
    expect(r.linked, 1);
    expect(r.inserted, 0);
    expect(rig.ledger.transactions['ap-2']!.amount, -1);
    final SyncReview q = (await SyncReview.load(rig.store)).single;
    expect((q.yes, q.no), ('Use £60.00', 'Use £1.00'));
    await rig.sync.confirmMatch(q);
    expect(rig.ledger.transactions['ap-2']!.amount, -60);
  });

  test('learns from a re-categorisation and applies it to new imports',
      () async {
    await approve();
    rig.fake.addTx(fakeTx('tx_p1', now.subtract(const Duration(days: 1)), -499,
        merchant: 'Fake Sandwich Bar', category: 'eating_out'));
    await rig.sync.run();
    final String pk = (await map()).records['tx_p1']!.pk;
    expect(rig.ledger.transactions[pk]!.categoryPk, CashewDefaultCategory.dining);

    // Omar moves it to Entertainment in the app.
    rig.ledger.setCategory(pk, CashewDefaultCategory.entertainment);
    rig.fake.now = now.add(const Duration(hours: 1));
    rig.fake.addTx(fakeTx('tx_p2', now.add(const Duration(minutes: 30)), -525,
        merchant: 'Fake Sandwich Bar', category: 'eating_out'));
    final MonzoSyncResult r = await rig.sync.run();
    expect(r.learned, 1);
    final MonzoImportMap m = await map();
    expect(m.records['tx_p1']!.categoryPk, CashewDefaultCategory.entertainment);
    expect(rig.ledger.transactions[m.records['tx_p2']!.pk]!.categoryPk,
        CashewDefaultCategory.entertainment);

    // Nothing new to learn the next time.
    expect(await rig.sync.learnCorrections(), 0);
  });

  test('a transaction deleted in the app is not re-created', () async {
    await approve();
    rig.fake.addTx(fakeTx('tx_del', now.subtract(const Duration(days: 1)), -100,
        merchant: 'Fake Deleted'));
    await rig.sync.run();
    rig.ledger.deleteInApp((await map()).records['tx_del']!.pk);
    rig.fake.now = now.add(const Duration(hours: 1));
    final MonzoSyncResult r = await rig.sync.run(forceFull: true);
    expect(r.inserted, 0);
    expect(rig.ledger.transactions, isEmpty);
    expect((await map()).records['tx_del']!.deleted, isTrue);
  });

  test('a pending payment he files under Savings in Monzo still settles',
      () async {
    await approve();
    rig.fake.addTx(fakeTx('tx_p', now.subtract(const Duration(days: 1)), -5000,
        merchant: 'Fake Broker', settled: false));
    await rig.sync.run();
    rig.fake.txById('tx_p')!
      ..['category'] = 'savings'
      ..['amount'] = -4500
      ..['settled'] = now.toIso8601String();
    rig.fake.now = now.add(const Duration(hours: 1));
    await rig.sync.run();
    expect(rig.ledger.transactions.values.single.amount, -45);
    expect((await map()).records['tx_p']!.settled, isTrue);
  });

  test('switching account reads that account from as far back as Monzo allows',
      () async {
    await approve();
    rig.fake.addTx(fakeTx('tx_1', now.subtract(const Duration(days: 1)), -100,
        merchant: 'Fake Recent'));
    await rig.sync.run();
    rig.fake.now = now.add(const Duration(hours: 1));
    await rig.sync.chooseAccount(MonzoAccount.fromJson({
      ...rig.fake.accounts.first,
      'id': 'acc_FAKEJOINT',
    }));
    rig.fake.requests.clear();
    final MonzoSyncResult r = await rig.sync.run();
    final q = rig.fake.requestsTo('/transactions').first.url.queryParameters;
    expect(q['account_id'], 'acc_FAKEJOINT');
    expect(now.difference(DateTime.parse(q['since']!)).inDays,
        greaterThanOrEqualTo(88));
    expect(r.partial, isTrue, reason: 'he is told older ones are missing');

    // Choosing the same one again changes nothing.
    rig.fake.now = now.add(const Duration(hours: 2));
    await rig.sync.chooseAccount(MonzoAccount.fromJson({
      ...rig.fake.accounts.first,
      'id': 'acc_FAKEJOINT',
    }));
    expect((await MonzoSyncState.load(rig.store)).fullHistoryDone, isTrue);
  });

  test('a closed saved account falls back to the open current account',
      () async {
    await approve();
    await rig.secrets.write('kerb.monzo.account_id', 'acc_FAKECLOSED');
    await rig.sync.run();
    expect(
        rig.fake.requestsTo('/transactions').first.url.queryParameters['account_id'],
        fakeAccountId);
  });

  test('lapsed approval surfaces as MonzoInsufficientPermissions', () async {
    await approve(ago: const Duration(days: 91));
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s.fullHistoryDone = true;
    await s.save(rig.store);
    rig.fake.approved = false;
    await expectLater(
        rig.sync.run(), throwsA(isA<MonzoInsufficientPermissions>()));
  });

  group('transfers', () {
    // Regression: Monzo labels payments to people `transfers`, which had no
    // Cashew match, so rent and money to family landed in Shopping and money
    // from family counted as income.
    Map<String, dynamic> transfer(String id, int pence, String who,
            {Duration ago = const Duration(days: 1)}) =>
        fakeTx(id, now.subtract(ago), pence,
            category: 'transfers',
            description: who,
            scheme: 'payport_faster_payments',
            counterparty: {'name': who, 'account_id': 'acc_FAKE_OTHER'});

    String categoryOf(MonzoImportMap m, String id) =>
        rig.ledger.transactions[m.records[id]!.pk]!.categoryPk;

    test('go to a Transfers category, both ways, never Shopping or income',
        () async {
      await approve();
      rig.fake.addTx(transfer('tx_rent', -50000, 'Fake Landlord'));
      rig.fake.addTx(transfer('tx_gift', 20000, 'Fake Relative',
          ago: const Duration(hours: 20)));
      rig.fake.addTx(fakeTx('tx_shop', now.subtract(const Duration(hours: 2)),
          -1000, merchant: 'Fake Shop', category: 'shopping'));
      await rig.sync.run();
      final MonzoImportMap m = await map();
      final MonzoSyncState s = await MonzoSyncState.load(rig.store);
      final String transfers = s.transfersCategoryPk!;
      expect(rig.ledger.categoryNames[transfers], 'Transfers');
      expect(categoryOf(m, 'tx_rent'), transfers);
      expect(categoryOf(m, 'tx_gift'), transfers);
      expect(categoryOf(m, 'tx_shop'), CashewDefaultCategory.shopping);

      // A second sync reuses the same category.
      rig.fake.now = now.add(const Duration(hours: 1));
      rig.fake.addTx(transfer('tx_rent2', -50000, 'Fake Landlord',
          ago: const Duration(minutes: -30)));
      await rig.sync.run();
      expect(categoryOf(await map(), 'tx_rent2'), transfers);
      expect(rig.ledger.categoryNames.values.where((n) => n == 'Transfers'),
          hasLength(1));
    });

    test('a payee he re-categorises keeps his choice', () async {
      await approve();
      rig.fake.addTx(transfer('tx_r1', -50000, 'Fake Landlord'));
      await rig.sync.run();
      rig.ledger.setCategory(
          (await map()).records['tx_r1']!.pk, CashewDefaultCategory.billsFees);
      rig.fake.now = now.add(const Duration(hours: 1));
      rig.fake.addTx(transfer('tx_r2', -50000, 'Fake Landlord',
          ago: const Duration(minutes: -30)));
      await rig.sync.run();
      expect(categoryOf(await map(), 'tx_r2'), CashewDefaultCategory.billsFees);
    });

    test('a learned category that cannot be used falls back to Transfers',
        () async {
      await approve();
      final MerchantCategoriser c = MerchantCategoriser(rig.store);
      await c.learn('Fake Friend', 'deleted-pk');
      await c.learn('Fake Relative', CashewDefaultCategory.income);
      rig.fake
        ..addTx(transfer('tx_f', -3000, 'Fake Friend'))
        ..addTx(transfer('tx_r', -2000, 'Fake Relative'));
      await rig.sync.run();
      final MonzoImportMap m = await map();
      expect(rig.ledger.categoryNames[categoryOf(m, 'tx_f')], 'Transfers');
      expect(rig.ledger.categoryNames[categoryOf(m, 'tx_r')], 'Transfers');
    });

    test('earlier imports in Shopping move once; his own corrections stay',
        () async {
      await approve();
      // As imported by build 24: transfers in Shopping, sync already done.
      final MonzoImportMap old = MonzoImportMap({});
      for (final (id, who) in [('tx_o1', 'Fake Landlord'), ('tx_o2', 'Fake Friend')]) {
        final String pk = await rig.ledger.insertTransaction(
            name: who, amount: -100, date: now,
            categoryPk: CashewDefaultCategory.shopping, walletPk: 'w');
        old.records[id] = MonzoImportRecord(
            pk: pk, categoryPk: CashewDefaultCategory.shopping, pence: -10000,
            created: now, merchant: who, sourceCategory: 'transfers');
      }
      await old.save(rig.store);
      // He had already moved the friend payment to Gifts himself.
      rig.ledger.setCategory(old.records['tx_o2']!.pk, CashewDefaultCategory.gifts);

      final MonzoSyncResult r = await rig.sync.run();
      final MonzoImportMap m = await map();
      final String transfers =
          (await MonzoSyncState.load(rig.store)).transfersCategoryPk!;
      expect(r.recategorised, 1);
      expect(categoryOf(m, 'tx_o1'), transfers);
      expect(categoryOf(m, 'tx_o2'), CashewDefaultCategory.gifts);

      // Runs once only: a later move back to Shopping is respected.
      rig.ledger.setCategory(m.records['tx_o1']!.pk, CashewDefaultCategory.shopping);
      rig.fake.now = now.add(const Duration(hours: 1));
      final MonzoSyncResult again = await rig.sync.run();
      expect(again.recategorised, 0);
      expect(categoryOf(await map(), 'tx_o1'), CashewDefaultCategory.shopping);
    });
  });
}
