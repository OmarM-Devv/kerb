// Test helper: a phone with Cashew's real database in a real file, the real
// backup and restore path (native.dart) and a fake Monzo.

import 'dart:ffi';
import 'dart:io';

import 'package:budget/database/platform/native.dart' as native;
import 'package:budget/database/tables.dart';
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/kerb_backup_app.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/cashew_monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/shortcuts/apple_pay_app.dart';
import 'package:budget/kerb/shortcuts/apple_pay_event.dart';
import 'package:budget/kerb/shortcuts/apple_pay_logger.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../monzo/fake_monzo.dart';
export '../monzo/fake_monzo.dart';

/// Why these tests can't run here, or null.
String? whyNoSqlite() {
  if (!Platform.isLinux) return null;
  try {
    DynamicLibrary.open('libsqlite3.so');
    return null;
  } catch (_) {
    return 'libsqlite3.so not installed';
  }
}

class Killed implements Exception {}

/// Dies on the [killAt]-th write, as if iOS closed the app there.
class MortalStore extends InMemoryKerbStore {
  int writes = 0;
  int? killAt;
  @override
  Future<void> setString(String key, String? value) async {
    writes++;
    if (killAt != null && writes >= killAt!) throw Killed();
    await super.setString(key, value);
  }
}

class Phone {
  late Directory dir;
  late MonzoTestRig rig;
  late MonzoSync sync;
  late MonzoService service;

  FakeMonzo get bank => rig.fake;
  KerbStore get store => rig.store;
  DateTime get now => rig.fake.now;

  static Future<Phone> start({FakeMonzo? sameBank}) async {
    final Phone p = Phone();
    p.dir = await Directory.systemTemp.createTemp('kerbphone');
    p._path();
    SharedPreferences.setMockInitialValues({'userSettings': '{"theme":"x"}'});
    sharedPreferences = await SharedPreferences.getInstance();
    appStateSettings = {"sharedBudgets": false, "selectedWalletPk": "0"};
    p.rig = MonzoTestRig();
    if (sameBank != null) {
      for (final t in sameBank.transactions) {
        p.rig.fake.addTx(t);
      }
      p.rig.fake.now = sameBank.now;
    }
    await p.rig.fake.connect(p.rig.secrets);
    KerbStore.instance = p.rig.store;
    p.sync = MonzoSync(
        api: p.rig.api,
        ledger: const CashewMonzoLedger(),
        store: p.rig.store,
        categoriser: MerchantCategoriser(p.rig.store),
        now: () => p.rig.fake.now);
    p.service = MonzoService(
        api: p.rig.api, sync: p.sync, store: p.rig.store,
        launcher: (_) async => true, now: () => p.rig.fake.now,
        pollInterval: Duration.zero);
    database = await native.constructDb('db');
    int order = 0;
    for (final (String pk, bool income) in [
      ("0", false), ("1", false), ("3", false), ("4", false), ("11", true)
    ]) {
      await database.into(database.categories).insert(
          CategoriesCompanion.insert(
              categoryPk: Value(pk), name: "Category $pk", order: order++,
              income: Value(income)));
    }
    await database.into(database.wallets).insert(WalletsCompanion.insert(
        walletPk: const Value("0"), name: "Bank", order: 0,
        currency: const Value("gbp")));
    await p.approve();
    return p;
  }

  void _path() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => dir.path);
  }

  Future<void> stop() async {
    await database.close();
    await dir.delete(recursive: true);
  }

  Future<void> approve({Duration ago = const Duration(hours: 2)}) async {
    final MonzoSyncState s = await MonzoSyncState.load(store);
    s.approvedAt = now.subtract(ago);
    await s.save(store);
  }

  void later([Duration d = const Duration(hours: 1)]) =>
      rig.fake.now = now.add(d);

  Future<MonzoSyncResult> run({bool full = false}) async {
    later();
    return sync.run(forceFull: full);
  }

  /// [kerbData] false: as an older build wrote it, with no Kerb row.
  Future<Uint8List> backup({bool kerbData = true}) async {
    await backupSettings();
    if (!kerbData) {
      await (database.delete(database.appSettings)
            ..where((s) => s.settingsPk.equals(1)))
          .go();
    }
    final Uint8List b = (await native.getCurrentDBFileInfo()).dbFileBytes;
    return Uint8List.fromList(b);
  }

  Future<void> restart() async {
    await database.close();
    database = await native.constructDb('db');
    await kerbFinishRestore();
  }

  Future<void> restore(Uint8List b) async {
    await native.overwriteDefaultDB(b);
    await restart();
  }

  Future<List<Transaction>> rows() =>
      database.select(database.transactions).get();

  Future<int> total() async =>
      (await rows()).fold<int>(0, (s, t) => s + (t.amount * 100).round());

  int bankTotal() => bank.transactions
      .where((t) => (t['decline_reason'] ?? '') == '')
      .where((t) => !(t['metadata'] as Map).containsKey('pot_id'))
      .fold<int>(0, (s, t) => s + (t['amount'] as int));

  Future<MonzoImportMap> map() => MonzoImportMap.load(store);
  Future<List<SyncReview>> reviews() => SyncReview.load(store);
  Future<String> pkOf(String id) async => (await map()).records[id]!.pk;

  Future<void> edit(String pk,
      {String? name, double? amount, String? cat, DateTime? date}) async {
    final Transaction t = await database.getTransactionFromPk(pk);
    await database.createOrUpdateTransaction(
        t.copyWith(
            name: name ?? t.name, amount: amount ?? t.amount,
            categoryFk: cat ?? t.categoryFk,
            dateCreated: date ?? t.dateCreated),
        originalTransaction: t);
  }

  Future<ApplePayLogResult> tap(DateTime at, String merchant, String amount,
          {String card = 'Monzo'}) =>
      ApplePayLogger(
              backend: const DbApplePayBackend(),
              txns: const DbKerbSources(),
              store: store,
              categoriser: MerchantCategoriser(store),
              clock: () => at)
          .logParsed(applePayEventFromQueueItem({
        'merchant': merchant, 'amount': amount, 'card': card,
        'timestamp': at.toUtc().toIso8601String(),
      }, at));

  Future<String> dump() async => [
        for (final t in await rows())
          '${t.name}|${t.amount}|${t.dateCreated}|cat ${t.categoryFk}|w ${t.walletFk == "0" ? "Bank" : "other"}|${t.methodAdded}'
      ].join('\n') +
      '\nreviews:\n' + (await reviews()).map((r) => r.text).join('\n');
}
