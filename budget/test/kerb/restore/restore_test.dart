import 'dart:convert';
import 'dart:typed_data';

import 'package:budget/database/platform/native.dart' as native;
import 'package:budget/database/tables.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/own_accounts.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'phone.dart';

void main() {
  final String? skip = whyNoSqlite();
  if (skip != null) {
    test('Restore', () {}, skip: skip);
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  late Phone p;
  setUp(() async => p = await Phone.start());
  tearDown(() => p.stop());

  void ledger(int n, {int from = 0}) {
    for (int i = from; i < from + n; i++) {
      p.bank.addTx(fakeTx('tx_$i', p.now.subtract(Duration(days: 60 - i)),
          -(300 + i * 7), merchant: 'Shop ${String.fromCharCode(65 + i % 26)}x$i'));
    }
  }

  Future<void> matches(String when) async {
    expect(await p.total(), p.bankTotal(), reason: '$when\n${await p.dump()}');
  }

  Future<void> twoSyncs() async {
    await p.run();
    await matches('first sync');
    await p.run();
    await matches('second sync');
    await p.approve(ago: const Duration(minutes: 1));
    await p.run(full: true);
    await matches('full sync');
  }

  group('restore', () {
    for (final bool kerb in [true, false]) {
      test('current backup kerb=$kerb, same phone', () async {
        ledger(20);
        await p.run();
        await p.restore(await p.backup(kerbData: kerb));
        await twoSyncs();
      });
      test('older backup kerb=$kerb, same phone', () async {
        ledger(20);
        await p.run();
        final Uint8List b = await p.backup(kerbData: kerb);
        p.later(const Duration(days: 5));
        ledger(20, from: 20);
        await p.run();
        await p.restore(b);
        await twoSyncs();
      });
      test('older backup kerb=$kerb, new phone', () async {
        ledger(20);
        await p.run();
        final Uint8List b = await p.backup(kerbData: kerb);
        ledger(20, from: 20);
        final FakeMonzo bank = p.bank;
        await p.stop();
        p = await Phone.start(sameBank: bank);
        await p.restore(b);
        await p.approve();
        await twoSyncs();
      });
      test('older backup kerb=$kerb: a pending payment settled since', () async {
        p.bank.addTx(fakeTx('tx_fuel', p.now.subtract(const Duration(days: 1)),
            -9900, merchant: 'Fake Fuel', settled: false));
        await p.run();
        final Uint8List b = await p.backup(kerbData: kerb);
        p.later(const Duration(days: 1));
        p.bank.txById('tx_fuel')!
          ..['amount'] = -4210
          ..['settled'] = p.now.toIso8601String();
        await p.run();
        await matches('before restore');
        await p.restore(b);
        await twoSyncs();
      });
      test('older backup kerb=$kerb: a pending payment declined since', () async {
        p.bank.addTx(fakeTx('tx_h', p.now.subtract(const Duration(days: 1)),
            -2500, merchant: 'Fake Hotel', settled: false));
        await p.run();
        final Uint8List b = await p.backup(kerbData: kerb);
        p.later(const Duration(days: 1));
        p.bank.txById('tx_h')!['decline_reason'] = 'OTHER';
        await p.run();
        await matches('before restore');
        await p.restore(b);
        await twoSyncs();
      });
      test('older backup kerb=$kerb, new phone: pending settled since', () async {
        p.bank.addTx(fakeTx('tx_fuel', p.now.subtract(const Duration(days: 1)),
            -9900, merchant: 'Fake Fuel', settled: false));
        await p.run();
        final Uint8List b = await p.backup(kerbData: kerb);
        p.bank.txById('tx_fuel')!
          ..['amount'] = -4210
          ..['settled'] = p.now.toIso8601String();
        final FakeMonzo bank = p.bank;
        await p.stop();
        p = await Phone.start(sameBank: bank);
        await p.restore(b);
        await p.approve();
        await twoSyncs();
      });
      test('older backup kerb=$kerb, new phone: pending declined since', () async {
        p.bank.addTx(fakeTx('tx_h', p.now.subtract(const Duration(days: 1)),
            -2500, merchant: 'Fake Hotel', settled: false));
        await p.run();
        final Uint8List b = await p.backup(kerbData: kerb);
        p.bank.txById('tx_h')!['decline_reason'] = 'OTHER';
        final FakeMonzo bank = p.bank;
        await p.stop();
        p = await Phone.start(sameBank: bank);
        await p.restore(b);
        await p.approve();
        await twoSyncs();
      });
      test('older backup kerb=$kerb: own-account move filed since', () async {
        p.bank.addTx(fakeTx('tx_x', p.now.subtract(const Duration(days: 1)),
            -50000, category: 'transfers',
            counterparty: {'name': 'Fake Exchange'}));
        await p.run();
        final Uint8List b = await p.backup(kerbData: kerb);
        await OwnAccounts.savePayees(p.store, ['Fake Exchange']);
        await p.run();
        expect((await p.rows()).single.categoryFk, '0');
        await p.restore(b);
        await OwnAccounts.savePayees(p.store, ['Fake Exchange']);
        await p.run();
        await p.run();
        expect((await p.rows()).single.categoryFk, '0');
      });
      test('tap linked, then amount edited, restored kerb=$kerb on new phone',
          () async {
        final DateTime at = p.now.subtract(const Duration(days: 1));
        await p.tap(at, 'Fake Noodles', '£10.00');
        p.bank.addTx(fakeTx('tx_n', at.add(const Duration(seconds: 4)), -1000,
            merchant: 'Fake Noodles'));
        await p.run();
        await p.edit(await p.pkOf('tx_n'), amount: -5);
        final Uint8List b = await p.backup(kerbData: kerb);
        final FakeMonzo bank = p.bank;
        await p.stop();
        p = await Phone.start(sameBank: bank);
        await p.restore(b);
        await p.approve();
        await p.run();
        expect(await p.rows(), hasLength(1), reason: await p.dump());
      });
      test('tap linked, settled lower, restored kerb=$kerb on new phone',
          () async {
        final DateTime at = p.now.subtract(const Duration(days: 1));
        await p.tap(at, 'Fake Fuel', '£99.00');
        p.bank.addTx(fakeTx('tx_n', at.add(const Duration(seconds: 4)), -9900,
            merchant: 'Fake Fuel', settled: false));
        await p.run();
        final Uint8List b = await p.backup(kerbData: kerb);
        p.bank.txById('tx_n')!['amount'] = -4210;
        final FakeMonzo bank = p.bank;
        await p.stop();
        p = await Phone.start(sameBank: bank);
        await p.restore(b);
        await p.approve();
        await twoSyncs();
      });
    }

    test('Kerb backup 120 days old: gap imported or he is told', () async {
      ledger(5);
      await p.approve(ago: const Duration(minutes: -59));
      await p.run(full: true);
      expect((await MonzoSyncState.load(p.store)).fullHistoryPartial, isFalse);
      final Uint8List b = await p.backup();
      for (int i = 0; i < 24; i++) {
        p.later(const Duration(days: 5));
        p.bank.addTx(fakeTx('tx_n$i', p.now.subtract(const Duration(hours: 1)),
            -1000, merchant: 'Gap $i'));
        await p.run();
      }
      await matches('before restore');
      await p.restore(b);
      final r = await p.run();
      final int missing = await p.total() - p.bankTotal();
      final s = await MonzoSyncState.load(p.store);
      expect(missing == 0 || r.partial || s.fullHistoryPartial, isTrue,
          reason: 'missing ${missing / 100}, partial=${r.partial} '
              'fullHistoryPartial=${s.fullHistoryPartial}');
    });
  });

  group('identical payments', () {
    for (final int gapSec in [40, 3600]) {
      for (final String mode in ['sync', 'tap both', 'tap one', 'tap late']) {
        test('$mode, $gapSec s apart', () async {
          final DateTime a = p.now.subtract(const Duration(hours: 20));
          final DateTime b = a.add(Duration(seconds: gapSec));
          Future<void> taps() async {
            if (mode != 'tap one') await p.tap(a, 'Fake Coffee', '£3.20');
            await p.tap(b, 'Fake Coffee', '£3.20');
          }
          if (mode == 'tap both' || mode == 'tap one') await taps();
          p.bank
            ..addTx(fakeTx('tx_1', a.add(const Duration(seconds: 3)), -320,
                merchant: 'Fake Coffee'))
            ..addTx(fakeTx('tx_2', b.add(const Duration(seconds: 3)), -320,
                merchant: 'Fake Coffee'));
          await p.run();
          if (mode == 'tap late') await taps();
          await twoSyncs();
          final Uint8List old = await p.backup(kerbData: false);
          final FakeMonzo bank = p.bank;
          await p.stop();
          p = await Phone.start(sameBank: bank);
          await p.restore(old);
          await p.approve();
          await twoSyncs();
          expect(await p.rows(), hasLength(2));
        });
      }
    }
    test("two on another bank's card 90 s apart both survive", () async {
      final DateTime a = p.now.subtract(const Duration(hours: 2));
      await p.tap(a, 'Fake Coffee', '£3.20', card: 'Example Bank');
      final r = await p.tap(a.add(const Duration(seconds: 90)), 'Fake Coffee',
          '£3.20', card: 'Example Bank');
      expect(await p.total(), -640,
          reason: '${r.status}\n${await p.dump()}');
    });
    test('one online, one blank-merchant tap; he answers "Separate payment"',
        () async {
      final DateTime online = p.now.subtract(const Duration(hours: 20));
      final DateTime tapAt = online.add(const Duration(hours: 10));
      await p.tap(tapAt, '', '£10.00');
      p.bank
        ..addTx(fakeTx('tx_online', online, -1000, merchant: 'Fake Online'))
        ..addTx(fakeTx('tx_tap', tapAt.add(const Duration(seconds: 3)), -1000,
            merchant: 'Fake Cafe'));
      await p.run();
      await matches('before answering');
      // The closest pair is matched first, so there's nothing to ask.
      expect(await p.reviews(), isEmpty);
      expect(await p.pkOf('tx_tap'),
          (await p.rows()).firstWhere((t) => t.name.isEmpty).transactionPk);
    });
  });

  group('tap, pending, settled', () {
    for (final String when in ['before pending', 'before settled']) {
      for (final String what in ['category', 'amount', 'name']) {
        test('edit $what $when', () async {
          final DateTime at = p.now.subtract(const Duration(minutes: 30));
          await p.run(); // already connected and synced once
          p.bank.addTx(fakeTx('tx_old', p.now.subtract(const Duration(days: 2)),
              -100, merchant: 'Old'));
          await p.run();
          final String pk =
              (await p.tap(at, 'Fake Noodles', '£10.00')).transactionPk!;
          Future<void> edit() => switch (what) {
                'category' => p.edit(pk, cat: '4'),
                'amount' => p.edit(pk, amount: -5),
                _ => p.edit(pk, name: 'Lunch with Sam'),
              };
          if (when == 'before pending') await edit();
          p.bank.addTx(fakeTx('tx_n', at.add(const Duration(seconds: 4)), -1000,
              merchant: 'Fake Noodles', settled: false));
          await p.run();
          if (when == 'before settled') await edit();
          p.bank.txById('tx_n')!
            ..['amount'] = -1150
            ..['settled'] = p.now.toIso8601String();
          await p.run();
          await p.run();
          final Transaction? t = await database.tryGetTransactionFromPk(pk);
          expect(await p.rows(), hasLength(2),
              reason: 'total ${await p.total()} bank ${p.bankTotal()}\n${await p.dump()}');
          if (what == 'category') expect(t!.categoryFk, '4');
          expect(t!.amount, what == 'amount' ? -5 : -11.5);
          if (what == 'amount') expect(await p.reviews(), isNotEmpty);
        });
      }
    }
  });

  group('deletion', () {
    for (final bool syncFirst in [true, false]) {
      test('deleted, sync=$syncFirst, backup, restore, sync', () async {
        ledger(5);
        await p.run();
        await database.deleteTransaction(await p.pkOf('tx_2'));
        if (syncFirst) await p.run();
        final Uint8List b = await p.backup();
        await p.restore(b);
        await p.run();
        await p.run(full: true);
        expect(await p.rows(), hasLength(4));
        final FakeMonzo bank = p.bank;
        await p.stop();
        p = await Phone.start(sameBank: bank);
        await p.restore(b);
        await p.approve(ago: const Duration(minutes: 1));
        await p.run(full: true);
        expect(await p.rows(), hasLength(4));
      });
    }
    test('deleted, then a backup without Kerb data on a new phone', () async {
      ledger(5);
      await p.run();
      await database.deleteTransaction(await p.pkOf('tx_2'));
      final Uint8List b = await p.backup(kerbData: false);
      final FakeMonzo bank = p.bank;
      await p.stop();
      p = await Phone.start(sameBank: bank);
      await p.restore(b);
      await p.approve();
      await p.run();
      expect(await p.rows(), hasLength(4), reason: await p.dump());

      // Only the app knows it was deleted, not which one, so it asks.
      final SyncReview q = (await p.reviews()).single;
      expect((q.id, q.kind), ('tx_2', ReviewKind.add));
      await p.sync.confirmMatch(q);
      await p.run();
      await matches('after "Add it"');
      expect(await p.reviews(), isEmpty);
    });
    test('an old deletion that dropped off the list is asked about', () async {
      ledger(5);
      final Uint8List b = await p.backup(kerbData: false);
      await p.run();
      final MonzoImportMap m = await p.map();
      m.records['tx_2']!.deleted = true; // as an older build marked it
      await m.save(p.store);
      await p.restore(b);
      await sharedPreferences.setString('recentlyDeletedTransactions',
          jsonEncode([for (int i = 0; i < 50; i++) {'key': 'gone-$i'}]));
      await p.run();
      expect(await p.rows(), hasLength(4));
      final SyncReview q = (await p.reviews()).single;
      await p.sync.splitMatch(q); // "Leave it out"
      await p.run(full: true);
      expect(await p.rows(), hasLength(4));
      expect(await p.reviews(), isEmpty);
    });
  });

  group('upgrade from main', () {
    test('clean state: nothing changes', () async {
      ledger(30);
      await p.run();
      final before = {for (final t in await p.rows()) t.transactionPk: (t.amount, t.categoryFk, t.name, t.walletFk)};
      await p.run();
      await p.run(full: true);
      expect({for (final t in await p.rows()) t.transactionPk: (t.amount, t.categoryFk, t.name, t.walletFk)}, before);
    });
    test('deleted by him, then an older backup was restored on main', () async {
      ledger(10);
      final Uint8List b = await p.backup(kerbData: false);
      await p.run();
      await database.deleteTransaction(await p.pkOf('tx_2'));
      // main: sync marks it deleted in the map
      final MonzoImportMap m = await p.map();
      m.records['tx_2']!.deleted = true;
      await m.save(p.store);
      // main's restore: only the file is replaced; main then marks the rest
      await native.overwriteDefaultDB(b);
      await kerbClearRestorePending(p.store);
      await p.restart();
      for (final r in m.records.values) {
        r.deleted = true;
      }
      await m.save(p.store);
      await p.run();
      expect((await p.rows()).map((t) => t.name), isNot(contains('Shop Cx2')),
          reason: await p.dump());
    });
    test('he re-added a lost payment by hand before upgrading', () async {
      p.bank.addTx(fakeTx('tx_r', p.now.subtract(const Duration(days: 9)),
          -80000, merchant: 'Fake Rent'));
      await p.run();
      final MonzoImportRecord r = (await p.map()).records['tx_r']!;
      await (database.delete(database.transactions)
            ..where((t) => t.transactionPk.equals(r.pk)))
          .go(); // the restored backup lacks it
      final MonzoImportMap m = await p.map();
      m.records['tx_r']!.deleted = true;
      await m.save(p.store);
      await database.createOrUpdateTransaction(
          Transaction(
              transactionPk: '-1', name: 'Fake Rent', amount: -800, note: '',
              categoryFk: '3',
              walletFk: (await MonzoSyncState.load(p.store)).walletPk!,
              dateCreated: r.created.toLocal(), income: false, paid: true,
              skipPaid: false),
          insert: true);
      await matches('before upgrading');
      await p.run();
      expect(await p.total() == p.bankTotal() || (await p.reviews()).isNotEmpty,
          isTrue, reason: await p.dump());
    });
  });

  group('Monzo card with another name', () {
    for (final (String m, int lag) in [
      ('', 4), ('TfL Travel Charge', 4), ('Transport for London', 4),
      ('Transport for London', 300)
    ]) {
      test('tap "$m", Monzo $lag s later', () async {
        p.bank.addTx(fakeTx('tx_old', p.now.subtract(const Duration(days: 2)),
            -100, merchant: 'Old'));
        await p.run();
        final DateTime at = p.now.subtract(const Duration(minutes: 30));
        await p.tap(at, m, '£8.50', card: 'Debit Card');
        p.bank.addTx(fakeTx('tx_t', at.add(Duration(seconds: lag)), -850,
            merchant: 'Transport for London'));
        await p.run();
        final int n = (await p.reviews()).length;
        expect(await p.total(), -950,
            reason: 'reviews: $n\n${await p.dump()}');
      });
    }
    test('after confirming the card once, the next blank tap is not doubled',
        () async {
      final DateTime at = p.now.subtract(const Duration(hours: 3));
      await p.tap(at, 'Fake Cafe', '£8.50', card: 'Debit Card');
      p.bank.addTx(fakeTx('tx_t', at.add(const Duration(seconds: 4)), -850,
          merchant: 'Fake Cafe'));
      await p.run();
      await p.sync.confirmMatch((await p.reviews()).single);
      final DateTime b = p.now.subtract(const Duration(minutes: 20));
      await p.tap(b, '', '£4.00', card: 'Debit Card');
      p.bank.addTx(fakeTx('tx_u', b.add(const Duration(seconds: 4)), -400,
          merchant: 'Other Shop'));
      await p.run();
      await matches('after confirming');
    });
  });

  group('money movements', () {
    test('refund, pot, own account', () async {
      final DateTime d = p.now.subtract(const Duration(days: 5));
      p.bank
        ..addTx(fakeTx('tx_buy', d, -3000, merchant: 'Fake Shop', category: 'shopping'))
        ..addTx(fakeTx('tx_ref', d.add(const Duration(days: 1)), 3000,
            merchant: 'Fake Shop', category: 'shopping'))
        ..addTx(fakeTx('tx_pot', d, -10000, scheme: 'uk_retail_pot',
            metadata: {'pot_id': 'pot_FAKE1'}, description: 'pot_FAKE1'))
        ..addTx(fakeTx('tx_own', d, -20000, category: 'transfers',
            counterparty: {'name': 'Fake Exchange'}));
      await OwnAccounts.savePayees(p.store, ['Fake Exchange']);
      await p.run();
      await matches('sync');
      final Map<String, String> cat = {for (final t in await p.rows()) t.name + t.amount.toString(): t.categoryFk};
      expect(cat['Fake Exchange-200.0'], '0');
      final Uint8List b = await p.backup(kerbData: false);
      p.store.setString(MonzoImportMap.storeKey, null);
      await p.restore(b);
      await twoSyncs();
      expect((await p.rows()).length, 3);
    });
  });

  test('secrets: raw backup file bytes', () async {
    ledger(3);
    p.bank.accounts.first['account_number'] = '73518264';
    p.bank.accounts.first['sort_code'] = '040004';
    await p.run();
    final String raw = latin1.decode(await p.backup());
    for (final e in p.rig.secrets.values.entries) {
      expect(raw.contains(e.value), isFalse, reason: e.key);
      expect(raw.contains(e.key), isFalse, reason: e.key);
    }
    expect(raw.contains('73518264'), isFalse);
    expect(raw.contains('040004'), isFalse);
    expect(raw.contains('8264'), isFalse, reason: 'last 4 digits of the account number');
  });
}
