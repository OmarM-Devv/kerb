import 'dart:io';
import 'dart:typed_data';

import 'package:budget/database/platform/native.dart' as native;
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/cashew_monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/shortcuts/apple_pay_app.dart';
import 'package:budget/kerb/shortcuts/apple_pay_logger.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'phone.dart';

/// Runs [before] on each /transactions reply, before handing it over.
class HookClient extends http.BaseClient {
  HookClient(this.inner, this.before);
  final http.Client inner;
  final Future<void> Function() before;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) async {
    final res = await inner.send(r);
    if (r.url.path == '/transactions') await before();
    return res;
  }
}

void main() {
  final String? skip = whyNoSqlite();
  if (skip != null) {
    test('Interrupted', () {}, skip: skip);
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  late Phone p;
  setUp(() async => p = await Phone.start());
  tearDown(() => p.stop());

  MonzoSync syncOn(KerbStore store, [http.Client? c]) => MonzoSync(
      api: c == null
          ? p.rig.api
          : MonzoApiClient(
              httpClient: c, secrets: p.rig.secrets, now: () => p.now),
      ledger: const CashewMonzoLedger(),
      store: store,
      categoriser: MerchantCategoriser(store),
      now: () => p.now);

  test('app dies at any point of a sync', () async {
    // Existing state, then a sync with: new payments, a tap to link, a
    // settle, a decline.
    p.bank
      ..addTx(fakeTx('tx_a', p.now.subtract(const Duration(days: 1)), -9900,
          merchant: 'Fake Fuel', settled: false))
      ..addTx(fakeTx('tx_b', p.now.subtract(const Duration(days: 1, hours: 1)),
          -2500, merchant: 'Fake Hotel', settled: false));
    await p.run();
    final DateTime at = p.now.subtract(const Duration(minutes: 5));
    await p.tap(at, 'Fake Cafe', '£4.00');
    p.bank.txById('tx_a')!['amount'] = -4210;
    p.bank.txById('tx_b')!['decline_reason'] = 'X';
    p.bank
      ..addTx(fakeTx('tx_c', at.add(const Duration(seconds: 3)), -400,
          merchant: 'Fake Cafe'))
      ..addTx(fakeTx('tx_d', at.add(const Duration(minutes: 1)), -700,
          merchant: 'Fake D'))
      ..addTx(fakeTx('tx_e', at.add(const Duration(minutes: 1, seconds: 9)), -700,
          merchant: 'Fake D'));
    final Uint8List db = Uint8List.fromList(
        (await native.getCurrentDBFileInfo()).dbFileBytes);
    final Map<String, String> state = {...p.rig.store.values};
    final List<String> bad = [];
    int k = 1;
    for (; k < 200; k++) {
      final MortalStore s = MortalStore()..values.addAll(state);
      KerbStore.instance = s;
      await database.close();
      await native.overwriteDefaultDB(db);
      s.values.remove('restore.pending');
      database = await native.constructDb('db');
      s.writes = 0;
      s.killAt = k;
      bool died = false;
      p.later(const Duration(minutes: 1));
      try {
        await syncOn(s).run();
      } on Killed {
        died = true;
      }
      if (!died) break;
      s.killAt = null;
      await database.close();
      database = await native.constructDb('db');
      for (int i = 0; i < 2; i++) {
        p.later(const Duration(minutes: 1));
        await syncOn(s).run();
      }
      if (await p.total() != p.bankTotal() || (await p.rows()).length != 5) {
        bad.add('write $k: ${await p.total()} vs ${p.bankTotal()}');
      }
    }
    expect(k, greaterThan(3));
    expect(bad, isEmpty);
  });

  test('app dies at any point of finishing a restore', () async {
    for (int i = 0; i < 6; i++) {
      p.bank.addTx(fakeTx('tx_$i', p.now.subtract(Duration(days: 20 - i)),
          -100 * (i + 1), merchant: 'Shop $i'));
    }
    await p.run();
    await p.store.setString('caps.list', 'saved');
    final Uint8List b = await p.backup();
    p.bank.addTx(fakeTx('tx_9', p.now, -900, merchant: 'Shop 9'));
    await p.run();
    await p.store.setString('caps.list', 'newer');
    final Map<String, String> state = {...p.rig.store.values};
    int k = 1;
    for (; k < 100; k++) {
      final MortalStore s = MortalStore()..values.addAll(state);
      KerbStore.instance = s;
      await native.overwriteDefaultDB(b);
      s.writes = 0;
      s.killAt = k;
      await p.restart(); // swallows the failure, as in the app
      final bool died = s.writes >= k;
      s.killAt = null;
      await p.restart();
      expect(await kerbRestorePending(s), isFalse);
      expect(s.values['caps.list'], 'saved');
      p.later();
      await syncOn(s).run();
      expect(await p.total(), p.bankTotal(), reason: 'write $k');
      if (!died) break;
    }
  });

  test('app dies after the file is replaced, before the mark', () async {
    p.bank.addTx(fakeTx('tx_f', p.now.subtract(const Duration(days: 1)), -9900,
        merchant: 'Fake Fuel', settled: false));
    await p.run();
    final Uint8List b = await p.backup();
    p.bank.txById('tx_f')!
      ..['amount'] = -4210
      ..['settled'] = p.now.toIso8601String();
    await p.run();
    await native.overwriteDefaultDB(b);
    await kerbClearRestorePending(p.store); // never got that far
    await p.restart();
    await p.run();
    await p.run();
    expect(await p.total(), p.bankTotal(), reason: await p.dump());
  });

  test('app dies halfway through writing the backup file', () async {
    p.bank.addTx(fakeTx('tx_1', p.now.subtract(const Duration(days: 1)), -100,
        merchant: 'Shop'));
    await p.run();
    final Uint8List b = await p.backup();
    File('${p.dir.path}/db.restore.part')
        .writeAsBytesSync(Uint8List.sublistView(b, 0, b.length ~/ 2));
    await p.restart();
    expect(await p.rows(), hasLength(1));
    expect(await kerbRestorePending(p.store), isFalse);
  });

  test('queue: dies after saving, before clearing', () async {
    final DateTime at = p.now;
    final Map<String, String> item = {
      'merchant': 'Fake Cafe', 'amount': '£4.00', 'card': 'Monzo',
      'timestamp': at.toUtc().toIso8601String()
    };
    ApplePayLogger logger() => ApplePayLogger(
        backend: const DbApplePayBackend(), txns: const DbKerbSources(),
        store: p.store, clock: () => at);
    await expectLater(
        logger().logQueue([item], onDone: (_) async => throw Killed()),
        throwsA(isA<Killed>()));
    await p.restart();
    await logger().logQueue([item]);
    expect(await p.rows(), hasLength(1));
  });

  test('"Separate payment": dies before the map is saved', () async {
    final DateTime at = p.now.subtract(const Duration(hours: 5));
    await p.tap(at, 'Fake Cafe', '£4.00', card: 'Example Bank');
    p.bank.addTx(fakeTx('tx_c', at.add(const Duration(seconds: 50)), -400,
        merchant: 'Fake Cafe'));
    await p.run();
    final MortalStore s = MortalStore()..values.addAll(p.rig.store.values);
    final SyncReview q = (await SyncReview.load(s)).single;
    s.killAt = 1;
    await expectLater(syncOn(s).splitMatch(q), throwsA(isA<Killed>()));
    s.killAt = null;
    await syncOn(s).splitMatch((await SyncReview.load(s)).single);
    p.later();
    await syncOn(s).run();
    expect(await p.rows(), hasLength(2), reason: await p.dump());
  });

  test('restore while a sync is running, then restart', () async {
    for (int i = 0; i < 400; i++) {
      p.bank.addTx(fakeTx('tx_$i', p.now.subtract(Duration(hours: 1500 - i * 3)),
          -100 - i, merchant: 'Shop $i'));
    }
    await p.run();
    final Uint8List b = await p.backup();
    for (int i = 0; i < 300; i++) {
      p.bank.addTx(fakeTx('tx_n$i', p.now.subtract(Duration(hours: 300 - i)),
          -5000 - i, merchant: 'New $i'));
    }
    p.later();
    int n = 0;
    final MonzoSync sync = syncOn(
        p.store,
        HookClient(p.bank.client, () async {
          if (++n == 2) await native.overwriteDefaultDB(b);
        }));
    final MonzoService service = MonzoService(
        api: sync.api, sync: sync, store: p.store, now: () => p.now);
    await service.syncNow(forceFull: true);
    await p.restart();
    Object? err;
    try {
      final chk = await database.customSelect('PRAGMA integrity_check').get();
      expect(chk.first.data.values.first, 'ok');
      await p.run();
      await p.run();
      expect(await p.total(), p.bankTotal());
    } catch (e) {
      err = e;
    }
    expect(err, isNull);
  });

  test('link tap between restore and restart', () async {
    final Uint8List b = await p.backup();
    await native.overwriteDefaultDB(b);
    // kerbHandleApplePayLink has no restore check; the queue does.
    final r = await p.tap(p.now, 'Fake Cafe', '£4.00', card: 'Example Bank');
    await p.restart();
    expect(await p.rows(), hasLength(1), reason: '${r.status}');
  });

  test('tap by link while a sync is running', () async {
    p.bank.addTx(fakeTx('tx_0', p.now.subtract(const Duration(days: 2)), -100,
        merchant: 'Old'));
    await p.run();
    int doubled = 0, lost = 0;
    final Map<String, int> errors = {};
    const int tries = 60;
    for (int i = 0; i < tries; i++) {
      p.later(const Duration(days: 3));
      final DateTime at = p.now.subtract(const Duration(seconds: 20));
      p.bank.addTx(fakeTx('tx_r$i', at.add(const Duration(seconds: 2)),
          -1000 - i, merchant: 'Fake Cafe'));
      Future<void>? t;
      try {
        await syncOn(p.store, HookClient(p.bank.client, () async {
          t ??= p
              .tap(at, 'Fake Cafe', '£${((1000 + i) / 100).toStringAsFixed(2)}')
              .then((_) {}, onError: (e) => errors.update('tap $e'.split(',').first, (n) => n + 1, ifAbsent: () => 1));
          await Future<void>.delayed(Duration(milliseconds: i % 20));
        })).run();
      } catch (e) {
        errors.update('sync $e'.split(',').first, (n) => n + 1, ifAbsent: () => 1);
      }
      await t;
      p.later(const Duration(minutes: 11));
      await syncOn(p.store).run();
      final int rows = (await p.rows())
          .where((x) => (x.amount * 100).round() == -1000 - i)
          .length;
      if (rows > 1) doubled++;
      if (rows == 0) lost++;
    }
    expect(doubled + lost, 0);
    expect(errors, isEmpty);
  });

  test('tapped, then Monzo declines it', () async {
    p.bank.addTx(fakeTx('tx_0', p.now.subtract(const Duration(days: 2)), -100,
        merchant: 'Old'));
    await p.run();
    final DateTime at = p.now.subtract(const Duration(minutes: 2));
    await p.tap(at, 'Fake Cafe', '£4.00');
    p.bank.addTx(fakeTx('tx_c', at.add(const Duration(seconds: 3)), -400,
        merchant: 'Fake Cafe', declineReason: 'INSUFFICIENT_FUNDS'));
    await p.run();
    expect(await p.total(), p.bankTotal(), reason: await p.dump());
  });

  test('new build: deleted, then an older backup without the payment',
      () async {
    final Uint8List b = await p.backup(kerbData: false);
    p.bank.addTx(fakeTx('tx_0', p.now.subtract(const Duration(days: 2)), -100,
        merchant: 'Old'));
    await p.run();
    await database.deleteTransaction(await p.pkOf('tx_0'));
    await p.run();
    await p.restore(b);
    await p.run();
    expect(await p.rows(), isEmpty, reason: await p.dump());
  });
}
