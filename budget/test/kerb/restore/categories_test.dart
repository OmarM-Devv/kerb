// Moving to Monzo's own category names, on a real database: once, without
// touching what he chose, and safe if it's cut short or a backup is restored.

import 'dart:typed_data';

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/cashew_monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'phone.dart';

void main() {
  final String? skip = whyNoSqlite();
  if (skip != null) {
    test('Categories', () {}, skip: skip);
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  late Phone p;

  Future<Map<String, String>> names() async => {
        for (final c in await database.getAllCategories()) c.categoryPk: c.name
      };

  /// Payment name -> category name.
  Future<Map<String, String>> filed() async {
    final Map<String, String> n = await names();
    return {for (final t in await p.rows()) t.name: n[t.categoryFk]!};
  }

  Future<void> rename(String pk, String name) =>
      (database.update(database.categories)
            ..where((c) => c.categoryPk.equals(pk)))
          .write(CategoriesCompanion(name: Value(name)));

  /// As the build before this one left it: Cashew's names, and General,
  /// Family and Cash in Shopping.
  Future<void> oldBuild(Map<String, (String, String)> payments,
      {Set<String> noSource = const {}}) async {
    await p.store.setString(MonzoSync.categoriesKey, null);
    await rename("1", "Dining");
    await rename("3", "Shopping");
    await rename("4", "Transit");
    await rename("11", "Income");
    final String wallet = await const CashewMonzoLedger().ensureMonzoWallet();
    final MonzoSyncState s = await MonzoSyncState.load(p.store);
    s
      ..walletPk = wallet
      ..fullHistoryDone = true
      ..lastSyncAt = p.now
      ..lastTransactionAt = p.now;
    await s.save(p.store);
    final MonzoImportMap map = await MonzoImportMap.load(p.store);
    int i = 0;
    for (final e in payments.entries) {
      final DateTime at = p.now.subtract(Duration(days: 20, hours: i++));
      p.bank.addTx(fakeTx('tx_${e.key}', at, -100 - i,
          merchant: e.key, category: e.value.$1));
      final String pk = await const CashewMonzoLedger().insertTransaction(
          name: e.key, amount: (-100 - i) / 100, date: at.toLocal(),
          categoryPk: e.value.$2, walletPk: wallet);
      map.records['tx_${e.key}'] = MonzoImportRecord(
          pk: pk, categoryPk: e.value.$2, pence: -100 - i, created: at,
          merchant: e.key, settled: true,
          sourceCategory: noSource.contains(e.key) ? null : e.value.$1);
    }
    await map.save(p.store);
  }

  setUp(() async => p = await Phone.start());
  tearDown(() => p.stop());

  test('names and past payments change once, offline, as Kerb opens', () async {
    await oldBuild({
      'Fake Cafe': ('eating_out', '1'),
      'Fake Shop': ('shopping', '3'),
      'Fake Odd': ('general', '3'),
      'Fake Nan': ('family', '3'),
      'Fake ATM': ('cash', '3'),
      'Fake Own': ('category_0000FAKE', '3'),
    });
    await p.restart();
    expect(await filed(), {
      'Fake Cafe': 'Eating out',
      'Fake Shop': 'Shopping',
      'Fake Odd': 'General',
      'Fake Nan': 'Family',
      'Fake ATM': 'Cash',
      'Fake Own': 'General',
    });
    expect((await names())['4'], 'Transport');
    expect(p.bank.requests, isEmpty);
    // Kerb's own moves teach nothing about the shops.
    await p.run();
    expect(await p.store.getJson(MerchantCategoriser.storeKey), isNull);

    // Once only: a name he picks afterwards stays, even the old one.
    await rename("1", "Dining");
    await p.restart();
    await p.run();
    expect((await names())['1'], 'Dining');
    expect((await filed())['Fake Cafe'], 'Dining');
  });

  test('categories he renamed, made or deleted are left alone', () async {
    await oldBuild({
      'Fake Cafe': ('eating_out', '1'),
      'Fake Nan': ('family', '3'),
      'Fake ATM': ('cash', '3'),
      'Fake Odd': ('general', '3'),
    });
    await rename("1", "My food");
    await database.into(database.categories).insert(
        CategoriesCompanion.insert(
            categoryPk: const Value("his"), name: "Family", order: 20));
    await database.createDeleteLog(
        DeleteLogType.TransactionCategory, 'monzo-cash');
    await p.restart();
    expect(await filed(), {
      'Fake Cafe': 'My food',
      'Fake Nan': 'Family',
      'Fake ATM': 'General',
      'Fake Odd': 'General',
    });
    expect((await names()).values.where((n) => n == 'Family'), hasLength(1));
    expect((await names()).containsKey('monzo-cash'), isFalse);
  });

  test('a payment he moved, or a shop he taught, stays where he put it',
      () async {
    await oldBuild({
      'Fake Odd': ('general', '3'),
      'Fake Moved': ('general', '3'),
      'Fake Taught': ('general', '3'),
      'Fake Earlier': ('general', '4'),
    });
    await p.edit(await p.pkOf('tx_Fake Moved'), cat: '4'); // not synced since
    await MerchantCategoriser(p.store).learn('Fake Taught', '3');
    await p.restart();
    await p.run();
    expect(await filed(), {
      'Fake Odd': 'General',
      'Fake Moved': 'Transport',
      'Fake Taught': 'Shopping',
      'Fake Earlier': 'Transport',
    });
    // Nor does a later change in Monzo move them.
    for (final String id in ['Moved', 'Taught', 'Earlier']) {
      p.bank.txById('tx_Fake $id')!['category'] = 'eating_out';
    }
    p.later(const Duration(hours: 7));
    await p.run();
    expect((await filed()).values.where((c) => c == 'Eating out'), isEmpty);
  });

  test('cut short at any point, it finishes next time and learns nothing',
      () async {
    await oldBuild({
      'Fake Odd': ('general', '3'),
      'Fake Nan': ('family', '3'),
    });
    final Map<String, String> before = {...p.rig.store.values};
    final Uint8List db = await p.backup(kerbData: false);
    for (int at = 1; at < 12; at++) {
      await p.restore(db); // the old rows again
      final MortalStore s = MortalStore()..values.addAll(before);
      MonzoSync sync() => MonzoSync(
          api: p.rig.api, ledger: const CashewMonzoLedger(), store: s,
          categoriser: MerchantCategoriser(s), now: () => p.now);
      s.killAt = at;
      try {
        await sync().useMonzoCategories();
      } on Killed {
        // Closed there.
      }
      s.killAt = null;
      await sync().useMonzoCategories();
      expect(await filed(), {'Fake Odd': 'General', 'Fake Nan': 'Family'},
          reason: 'write $at');
      expect(await s.getJson(MerchantCategoriser.storeKey), isNull,
          reason: 'write $at');
    }
  });

  for (final bool kerb in [true, false]) {
    test('an older backup (Kerb data: $kerb) is brought up to date too',
        () async {
      await oldBuild({
        'Fake Cafe': ('eating_out', '1'),
        'Fake Odd': ('general', '3'),
      });
      final Uint8List old = await p.backup(kerbData: kerb);
      await p.restart();
      await p.run();
      expect((await filed())['Fake Odd'], 'General');
      await p.restore(old);
      p.later(const Duration(minutes: 11));
      await p.run();
      expect(await filed(),
          {'Fake Cafe': 'Eating out', 'Fake Odd': 'General'});
      expect(await p.store.getJson(MerchantCategoriser.storeKey), isNull);
    });
  }

  test("where Kerb never kept Monzo's category, the next sync fills it in",
      () async {
    await oldBuild({'Fake Odd': ('general', '3')}, noSource: {'Fake Odd'});
    await p.restart();
    expect((await filed())['Fake Odd'], 'Shopping');
    await p.run(); // 20 days back, further than a normal sync looks
    expect((await filed())['Fake Odd'], 'General');
  });

  test('a Shopping limit still works, and he is told it counts less',
      () async {
    await oldBuild({
      'Fake Shop': ('shopping', '3'),
      'Fake Odd': ('general', '3'),
      'Fake Nan': ('family', '3'),
    });
    final KerbStore store = p.store;
    await CapsStore(store).setCap(const CategoryCap(
        categoryPk: '3', limit: 50, period: CapPeriod.monthly));
    await p.restart();
    expect((await CapsStore(store).loadCaps()).single.categoryPk, '3');
    expect((await p.reviews()).single.text,
        startsWith('Your Shopping limit used to count Family, General too.'));
  });
}
