// Sync must survive a lost or out-of-step import map, single bad payments,
// late declines and a dead login.

import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/monzo/monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/own_accounts.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/shortcuts/apple_pay_card.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_monzo.dart';

void main() {
  late MonzoTestRig rig;
  late DateTime now;

  Future<void> approve() async {
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s.approvedAt = rig.fake.now.subtract(const Duration(minutes: 1));
    await s.save(rig.store);
  }

  Future<MonzoImportMap> map() => MonzoImportMap.load(rig.store);

  void later([Duration by = const Duration(hours: 1)]) =>
      rig.fake.now = rig.fake.now.add(by);

  setUp(() async {
    rig = MonzoTestRig();
    now = rig.fake.now;
    await rig.fake.connect(rig.secrets);
    await approve();
  });

  group('restored backup', () {
    test('without the import map: nothing is imported twice', () async {
      for (int i = 0; i < 5; i++) {
        rig.fake.addTx(fakeTx('tx_$i', now.subtract(Duration(days: 40 - i)),
            -300 - i, merchant: 'Fake Shop'));
      }
      await rig.sync.run();
      expect(rig.ledger.transactions, hasLength(5));

      // Reinstall and restore a database-only backup: Kerb's store is empty.
      rig.store.values.clear();
      later();
      await approve();
      await rig.sync.run(forceFull: true);
      expect(rig.ledger.transactions, hasLength(5));
      expect((await map()).records, hasLength(5));
    });

    test('older than the map: the missing payments come back', () async {
      rig.fake
        ..addTx(fakeTx('tx_a', now.subtract(const Duration(days: 30)), -500,
            merchant: 'Fake A'))
        ..addTx(fakeTx('tx_b', now.subtract(const Duration(days: 20)), -600,
            merchant: 'Fake B'))
        ..addTx(fakeTx('tx_c', now.subtract(const Duration(days: 1)), -700,
            merchant: 'Fake C'));
      await rig.sync.run();
      // The restored database is from before tx_b and tx_c. Cashew logs real
      // deletions in the database; there's no log for these.
      final MonzoImportMap m = await map();
      rig.ledger.transactions
        ..remove(m.records['tx_b']!.pk)
        ..remove(m.records['tx_c']!.pk);
      later();
      await rig.sync.run();
      expect(rig.ledger.transactions.values.map((t) => t.name).toSet(),
          {'Fake A', 'Fake B', 'Fake C'});
      expect((await map()).records.values.any((r) => r.deleted), isFalse);
    });

    test('payments an older build wrongly marked deleted come back; ones he '
        'deleted do not', () async {
      rig.fake
        ..addTx(fakeTx('tx_lost', now.subtract(const Duration(days: 20)), -500,
            merchant: 'Fake Lost'))
        ..addTx(fakeTx('tx_del', now.subtract(const Duration(days: 19)), -600,
            merchant: 'Fake Deleted'));
      await rig.sync.run();
      final MonzoImportMap m = await map();
      for (final MonzoImportRecord r in m.records.values) {
        r.deleted = true;
      }
      await m.save(rig.store);
      rig.ledger.transactions.remove(m.records['tx_lost']!.pk);
      rig.ledger.deleteInApp(m.records['tx_del']!.pk);
      later();
      await rig.sync.run();
      expect(rig.ledger.transactions.values.map((t) => t.name), ['Fake Lost']);
    });

    /// Changes a row the way he could in the app, then loses the import map.
    Future<void> editAndLoseMap(
        LedgerTransaction Function(LedgerTransaction t) edit) async {
      final LedgerTransaction t = rig.ledger.transactions.values.single;
      rig.ledger.transactions[t.pk] = edit(t);
      rig.store.values.clear();
      later();
      await approve();
      await rig.sync.run();
    }

    test('a row he edited is kept as he left it, and doubts are flagged',
        () async {
      final DateTime when = now.subtract(const Duration(days: 10));
      rig.fake.addTx(fakeTx('tx_1', when, -2000, merchant: 'Fake Shop'));
      await rig.sync.run();

      // Renamed, and seconds reset as Cashew does: still certain.
      await editAndLoseMap((t) => t.copyWith(
          name: 'My name', date: when.add(const Duration(seconds: 31))));
      expect(rig.ledger.transactions.values.single.name, 'My name');
      expect(await SyncReview.load(rig.store), isEmpty);

      // Amount changed after it settled, so it's his: kept, flagged.
      await editAndLoseMap((t) => t.copyWith(
          name: 'Fake Shop',
          amount: -10,
          modified: now.subtract(const Duration(days: 2))));
      expect(rig.ledger.transactions.values.single.amount, -10);
      expect((await SyncReview.load(rig.store)).single.text,
          allOf(contains('£10.00'), contains('£20.00')));

      // Date changed: matched on a best guess, flagged.
      await editAndLoseMap((t) => t.copyWith(
          amount: -20, date: when.subtract(const Duration(hours: 5))));
      expect(rig.ledger.transactions, hasLength(1));
      final SyncReview review = (await SyncReview.load(rig.store)).single;
      expect(review.matchedTo, isNotNull);

      // "Separate payment" adds Monzo's as its own row; his is untouched.
      final LedgerTransaction his = rig.ledger.transactions.values.single;
      await rig.sync.splitMatch(review);
      expect(rig.ledger.transactions, hasLength(2));
      expect(rig.ledger.transactions[his.pk], same(his));
      expect(await SyncReview.load(rig.store), isEmpty);
      later();
      await rig.sync.run(forceFull: true);
      expect(rig.ledger.transactions, hasLength(2));
    });

    test('an Apple Pay tap linked before the map was lost is linked again',
        () async {
      final DateTime when = now.subtract(const Duration(days: 4));
      rig.ledger.addApplePay(LedgerTransaction(
          pk: 'ap', name: 'Lunch with Sam', amount: -8, date: when,
          categoryPk: '1', walletPk: 'w'));
      rig.fake.addTx(fakeTx('tx_l', when.add(const Duration(seconds: 5)), -800,
          merchant: 'Fake Noodles'));
      await rig.sync.run();
      expect(rig.ledger.transactions.keys, ['ap']);
      expect((await map()).records['tx_l']!.pk, 'ap');
      expect(rig.ledger.transactions['ap']!.name, 'Lunch with Sam');
    });

    test('two real payments of the same amount both survive', () async {
      rig.fake
        ..addTx(fakeTx('tx_1', now.subtract(const Duration(days: 3)), -320,
            merchant: 'Fake Coffee'))
        ..addTx(fakeTx('tx_2', now.subtract(const Duration(days: 2)), -320,
            merchant: 'Fake Coffee'));
      await rig.sync.run();
      rig.store.values.clear();
      rig.fake.addTx(fakeTx('tx_3', now.subtract(const Duration(days: 1)), -320,
          merchant: 'Fake Coffee'));
      later();
      await approve();
      await rig.sync.run();
      expect(rig.ledger.transactions, hasLength(3));
      expect(await SyncReview.load(rig.store), isEmpty);
    });
  });

  test('"Separate payment" gives a tap to the payment that came later',
      () async {
    final DateTime online = now.subtract(const Duration(hours: 5));
    final DateTime at = now.subtract(const Duration(hours: 1));
    rig.ledger.addApplePay(LedgerTransaction(
        pk: 'ap', name: '', amount: -10, date: at, categoryPk: '1',
        walletPk: 'w'));
    rig.fake.addTx(fakeTx('tx_online', online, -1000, merchant: 'Fake Online'));
    await rig.sync.run(); // all it could be so far, but hours apart
    rig.fake.addTx(fakeTx('tx_tap', at.add(const Duration(seconds: 3)), -1000,
        merchant: 'Fake Cafe'));
    later();
    await rig.sync.run();
    expect(rig.ledger.transactions, hasLength(2));

    await rig.sync.splitMatch((await SyncReview.load(rig.store)).single);
    final MonzoImportMap m = await map();
    expect(rig.ledger.transactions, hasLength(2));
    expect(m.records['tx_tap']!.pk, 'ap');
    final LedgerTransaction own =
        rig.ledger.transactions[m.records['tx_online']!.pk]!;
    expect((own.name, own.date.toUtc()), ('Fake Online', online));
    expect(await SyncReview.load(rig.store), isEmpty);
  });

  test('not synced for over 90 days: he is told payments are missing',
      () async {
    await rig.sync.run();
    later(const Duration(days: 88));
    expect((await rig.sync.run()).partial, isFalse);
    later(const Duration(days: 120));
    expect((await rig.sync.run()).partial, isTrue);
    expect((await MonzoSyncState.load(rig.store)).fullHistoryPartial, isTrue);
  });

  group('taps from another card', () {
    LedgerTransaction tap(DateTime date, {String name = 'Fake Coffee'}) =>
        LedgerTransaction(
            pk: 'ap', name: name, amount: -3.2, date: date, categoryPk: '1',
            walletPk: 'other', card: 'Example Bank Debit');

    test('are not taken for a Monzo payment the same day', () async {
      final DateTime when = now.subtract(const Duration(days: 1));
      rig.ledger.addApplePay(tap(when));
      rig.fake.addTx(fakeTx('tx_c', when.add(const Duration(hours: 3)), -320,
          merchant: 'Fake Coffee'));
      final MonzoSyncResult r = await rig.sync.run();
      expect(r.linked, 0);
      expect(r.inserted, 1);
      expect(rig.ledger.transactions['ap']!.walletPk, 'other');
    });

    test('seconds apart at the same shop: one row, flagged; confirming files '
        'it under Monzo and remembers the card', () async {
      final DateTime when = now.subtract(const Duration(days: 1));
      rig.ledger.addApplePay(tap(when));
      rig.fake.addTx(fakeTx('tx_c', when.add(const Duration(seconds: 6)), -320,
          merchant: 'Fake Coffee'));
      await rig.sync.run();
      expect(rig.ledger.transactions, hasLength(1));
      expect(rig.ledger.transactions['ap']!.walletPk, 'other');

      await rig.sync.confirmMatch((await SyncReview.load(rig.store)).single);
      expect(await SyncReview.load(rig.store), isEmpty);
      final String wallet = (await MonzoSyncState.load(rig.store)).walletPk!;
      expect(rig.ledger.transactions['ap']!.walletPk, wallet);
      expect((await MonzoCards.load(rig.store)).isOther('Example Bank Debit'),
          isFalse);
    });
  });

  test('one pending payment that errors does not stop the sync', () async {
    rig.fake
      ..addTx(fakeTx('tx_gone', now.subtract(const Duration(days: 10)), -900,
          merchant: 'Fake Gone', settled: false))
      ..addTx(fakeTx('tx_fuel', now.subtract(const Duration(days: 9)), -9900,
          merchant: 'Fake Fuel', settled: false))
      ..addTx(fakeTx('tx_new', now.subtract(const Duration(days: 1)), -100,
          merchant: 'Fake New'));
    await rig.sync.run();
    rig.fake.transactions.removeWhere((t) => t['id'] == 'tx_gone');
    rig.fake.txById('tx_fuel')!['amount'] = -4210;
    later();
    final MonzoSyncResult r = await rig.sync.run();
    expect(r.updated, 1);
    expect((await MonzoSyncState.load(rig.store)).lastSyncAt, rig.fake.now);
    // Not known to be cancelled, so it's kept, flagged and not asked again.
    expect(rig.ledger.transactions, hasLength(3));
    expect((await SyncReview.load(rig.store)).single.id, 'tx_gone');
    rig.fake.requests.clear();
    later();
    await rig.sync.run();
    expect(rig.fake.requestsTo('/transactions/tx_gone'), isEmpty);
  });

  test('a pending payment Monzo no longer lists: he says if it was cancelled',
      () async {
    rig.fake
      ..addTx(fakeTx('tx_a', now.subtract(const Duration(days: 10)), -900,
          merchant: 'Fake A', settled: false))
      ..addTx(fakeTx('tx_b', now.subtract(const Duration(days: 9)), -800,
          merchant: 'Fake B', settled: false))
      ..addTx(fakeTx('tx_new', now.subtract(const Duration(days: 1)), -100,
          merchant: 'Fake New'));
    await rig.sync.run();
    rig.fake.transactions.removeWhere((t) => t['id'] != 'tx_new');
    later();
    await rig.sync.run();
    final Map<String, SyncReview> ask = {
      for (final SyncReview r in await SyncReview.load(rig.store)) r.id: r
    };
    expect(ask['tx_a']!.no, isNotNull);
    await rig.sync.confirmMatch(ask['tx_a']!);
    await rig.sync.splitMatch(ask['tx_b']!);
    expect(await SyncReview.load(rig.store), isEmpty);
    expect(
        {for (final t in rig.ledger.transactions.values) t.name: t.pence},
        {'Fake A': 0, 'Fake B': -800, 'Fake New': -100});
  });

  test('a question he has answered by changing the row goes away by itself',
      () async {
    for (final String id in ['tx_a', 'tx_b', 'tx_c']) {
      rig.fake.addTx(fakeTx(id, now.subtract(const Duration(days: 1)), -10000,
          merchant: 'Fake $id', settled: false));
    }
    await rig.sync.run();
    final MonzoImportMap m = await map();
    for (final String id in ['tx_a', 'tx_b', 'tx_c']) {
      await rig.ledger.updateAmount(m.records[id]!.pk, -50);
      rig.fake.txById(id)!['amount'] = -9000;
    }
    later();
    await rig.sync.run();
    expect(await SyncReview.load(rig.store), hasLength(3));
    await rig.ledger.updateAmount(m.records['tx_a']!.pk, -90);
    rig.ledger.deleteInApp(m.records['tx_b']!.pk);
    await rig.service().refreshStatus();
    expect((await SyncReview.load(rig.store)).single.id, 'tx_c');
    expect(syncReviewsWaiting.value, 1);
  });

  test('a pending payment that is later declined stops counting', () async {
    rig.fake.addTx(fakeTx('tx_p', now.subtract(const Duration(days: 1)), -2500,
        merchant: 'Fake Hotel', settled: false));
    await rig.sync.run();
    final String pk = (await map()).records['tx_p']!.pk;
    rig.fake.txById('tx_p')!['decline_reason'] = 'OTHER';
    later();
    await rig.sync.run();
    expect(rig.ledger.transactions[pk]!.amount, 0);
  });

  test('an amount he changed is not overwritten when Monzo settles or declines',
      () async {
    for (final String id in ['tx_s', 'tx_d']) {
      rig.fake.addTx(fakeTx(id, now.subtract(const Duration(days: 1)), -10000,
          merchant: 'Fake $id', settled: false));
    }
    await rig.sync.run();
    final MonzoImportMap m = await map();
    for (final String id in ['tx_s', 'tx_d']) {
      await rig.ledger.updateAmount(m.records[id]!.pk, -50);
    }
    rig.fake.txById('tx_s')!['amount'] = -9000;
    rig.fake.txById('tx_d')!['decline_reason'] = 'OTHER';
    later();
    await rig.sync.run();
    expect(rig.ledger.transactions.values.map((t) => t.amount), [-50, -50]);
    expect((await SyncReview.load(rig.store)).map((r) => r.id).toSet(),
        {'tx_s', 'tx_d'});
  });

  test('a payment he moves out of own accounts stays where he put it',
      () async {
    await OwnAccounts.savePayees(rig.store, ['Fake Exchange']);
    rig.fake.addTx(fakeTx('tx_x', now.subtract(const Duration(days: 1)), -5000,
        merchant: 'Fake Exchange'));
    await rig.sync.run();
    final String pk = (await map()).records['tx_x']!.pk;
    expect(rig.ledger.transactions[pk]!.categoryPk, '0');
    for (final String choice in [
      CashewDefaultCategory.gifts,
      CashewDefaultCategory.billsFees,
    ]) {
      await rig.ledger.setCategory(pk, choice);
      for (int i = 0; i < 2; i++) {
        later();
        await rig.sync.run();
        expect(rig.ledger.transactions[pk]!.categoryPk, choice);
      }
    }
  });

  test('a dead login after reinstalling asks to connect again', () async {
    // The Keychain survives a reinstall; Kerb's own state doesn't.
    rig.store.values.clear();
    rig.fake
      ..revokeAccessToken()
      ..refreshFails = true;
    final MonzoService service = rig.service();
    Object? thrown;
    try {
      await service.waitForApprovalAndImport();
    } catch (e) {
      thrown = e;
    }
    expect(service.status.value.phase, MonzoPhase.readyToConnect);
    expect(service.status.value.message, contains('Connect'));
    expect(thrown, isNull);
  });
}
