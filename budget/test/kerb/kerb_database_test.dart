// The parts that only a real Cashew database can prove: deletion logs, dates
// as stored, and Kerb's row in the settings table. Skipped where the machine
// has no SQLite library.

import 'dart:ffi';
import 'dart:io';

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_backup_app.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/cashew_monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/own_accounts.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/shortcuts/apple_pay_app.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'monzo/fake_monzo.dart';

String? _whyNot() {
  if (!Platform.isLinux) return null;
  try {
    DynamicLibrary.open('libsqlite3.so');
    return null;
  } catch (_) {
    return 'libsqlite3.so not installed';
  }
}

void main() {
  final String? skip = _whyNot();
  if (skip != null) {
    test('Kerb on a real database', () {}, skip: skip);
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  const CashewMonzoLedger ledger = CashewMonzoLedger();
  late MonzoTestRig rig;
  late MonzoSync sync;

  Future<List<Transaction>> rows() =>
      database.select(database.transactions).get();

  Future<void> approve() async {
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s.approvedAt = rig.fake.now.subtract(const Duration(minutes: 1));
    await s.save(rig.store);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sharedPreferences = await SharedPreferences.getInstance();
    appStateSettings = {"sharedBudgets": false, "selectedWalletPk": "0"};
    database = FinanceDatabase(NativeDatabase.memory());
    int order = 0;
    for (final (String pk, bool income) in [
      ("0", false), ("1", false), ("3", false), ("11", true) //
    ]) {
      await database.into(database.categories).insert(
          CategoriesCompanion.insert(
              categoryPk: Value(pk),
              name: "Category $pk",
              order: order++,
              income: Value(income)));
    }
    rig = MonzoTestRig();
    await rig.fake.connect(rig.secrets);
    KerbStore.instance = rig.store;
    sync = MonzoSync(
        api: rig.api,
        ledger: ledger,
        store: rig.store,
        categoriser: MerchantCategoriser(rig.store),
        now: () => rig.fake.now);
    await approve();
  });
  tearDown(() => database.close());

  test('rows are recognised after the import map is lost', () async {
    await OwnAccounts.savePayees(rig.store, ['Fake Exchange']);
    final DateTime now = rig.fake.now;
    rig.fake
      ..addTx(fakeTx('tx_1',
          now.subtract(const Duration(days: 3, seconds: 17, milliseconds: 432)),
          -500, merchant: 'Fake Shop'))
      // Filed as a balance correction: Cashew changes its seconds.
      ..addTx(fakeTx('tx_2', now.subtract(const Duration(days: 2, seconds: 5)),
          -900, merchant: 'Fake Exchange'));
    await sync.run();
    expect(await rows(), hasLength(2));

    rig.store.values.clear();
    await approve();
    final MonzoSyncResult r = await sync.run();
    expect(r.recognised, 2);
    expect(await rows(), hasLength(2));
    expect(await SyncReview.load(rig.store), isEmpty);
  });

  test('a logged deletion stays deleted; a row the backup lacks comes back',
      () async {
    final DateTime now = rig.fake.now;
    for (final String id in ['tx_deleted', 'tx_lacking', 'tx_kept']) {
      rig.fake.addTx(fakeTx(id, now.subtract(const Duration(days: 9)), -500,
          merchant: 'Fake $id'));
    }
    await sync.run();
    final MonzoImportMap m = await MonzoImportMap.load(rig.store);
    await database.deleteTransaction(m.records['tx_deleted']!.pk);
    await (database.delete(database.transactions)
          ..where((t) => t.transactionPk.equals(m.records['tx_lacking']!.pk)))
        .go();
    rig.fake.now = now.add(const Duration(hours: 1));
    await sync.run();
    expect((await rows()).map((t) => t.name).toSet(),
        {'Fake tx_lacking', 'Fake tx_kept'});
  });

  test("Kerb's state goes through Cashew's settings table", () async {
    await rig.store.setString('caps.list', 'mine');
    await database.createOrUpdateSettings(AppSetting(
        settingsPk: 0, settingsJSON: '{"theme":"x"}',
        dateUpdated: DateTime.now()));
    await kerbSaveStateForBackup();
    await kerbSaveStateForBackup();
    expect((await database.getSettings()).settingsJSON, '{"theme":"x"}');

    // No restore under way: never touches the live state.
    await rig.store.setString('caps.list', 'newer');
    await kerbFinishRestore();
    expect(rig.store.values['caps.list'], 'newer');

    await kerbMarkRestorePending(rig.store);
    await kerbFinishRestore();
    expect(rig.store.values['caps.list'], 'mine');
    expect(await kerbRestorePending(rig.store), isFalse);
  });

  test("another bank's tap never lands in the Monzo account", () async {
    final String monzo = await ledger.ensureMonzoWallet();
    const DbApplePayBackend backend = DbApplePayBackend();
    expect(await backend.walletPk(), monzo);
    final String other = await backend.walletPk(otherCard: 'Example Bank');
    expect(other, isNot(monzo));
    expect(await backend.walletPk(otherCard: 'Example Bank'), other);

    await backend.insert(
        title: 'Fake Shop', amount: -1, note: 'Apple Pay · Example Bank',
        categoryPk: '3', walletPk: other, date: DateTime(2026, 12, 1));
    final LedgerTransaction t = (await ledger.applePayTransactionsBetween(
            DateTime(2026, 11), DateTime(2027)))
        .single;
    expect(t.card, 'Example Bank');
  });
}
