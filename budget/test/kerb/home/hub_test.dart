// The real home screen on a real database. Skipped without SQLite.

import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/glance/glance_source.dart';
import 'package:budget/kerb/home/recent_view.dart';
import 'package:budget/kerb/home/setup_view.dart';
import 'package:budget/kerb/home/sort_sheet.dart';
import 'package:budget/kerb/home/wants_card_view.dart';
import 'package:budget/kerb/kerb_hub_page.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/review/data.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/defaultPreferences.dart';
import 'package:budget/struct/settings.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull, Column;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

bool _noSqlite() {
  if (!Platform.isLinux) return false;
  try {
    DynamicLibrary.open('libsqlite3.so');
    return false;
  } catch (_) {
    return true;
  }
}

void main() {
  if (_noSqlite()) {
    test('home on a real database', () {}, skip: 'libsqlite3.so not installed');
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  final DateTime now = DateTime.now();

  Future<void> pay(String pk, String name, double pounds, String category) =>
      database.into(database.transactions).insert(TransactionsCompanion.insert(
          transactionPk: Value(pk),
          name: name,
          amount: -pounds,
          note: '',
          categoryFk: category,
          walletFk: const Value('0'),
          dateCreated: Value(now),
          income: const Value(false),
          paid: const Value(true)));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    sharedPreferences = await SharedPreferences.getInstance();
    KerbStore.instance = InMemoryKerbStore();
    database = FinanceDatabase(NativeDatabase.memory());
    await database.into(database.wallets).insert(WalletsCompanion.insert(
        walletPk: const Value('0'),
        name: 'Fake Bank',
        order: 0,
        currency: const Value('gbp')));
    for (final String pk in ['1', '2', '3']) {
      await database.into(database.categories).insert(
          CategoriesCompanion.insert(
              categoryPk: Value(pk), name: 'Category $pk', order: int.parse(pk)));
    }
    await pay('a', 'Fake Clothes', 30, '3');
    await pay('b', 'Fake Clothes', 12, '3');
  });
  tearDown(() => database.close());

  test('fixing a category moves that payment and teaches Kerb the shop',
      () async {
    final List<Entry> rows =
        await readEntries(now.subtract(const Duration(days: 1)), now);
    expect(rows.map((e) => e.pk).toSet(), {'a', 'b'});
    await fixCategory(rows.firstWhere((e) => e.pk == 'a'), '2');
    final Map<String?, String> after = {
      for (final Entry e
          in await readEntries(now.subtract(const Duration(days: 1)), now))
        e.pk: e.categoryId
    };
    expect(after, {'a': '2', 'b': '3'});
    expect(await MerchantCategoriser().learnedCategoryPk('FAKE CLOTHES'), '2');
  });

  testWidgets('home: next step, sorting in two taps, and pulling to refresh',
      (tester) async {
    int updates = 0;
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      appStateSettings = {
        ...await getDefaultPreferences(),
        'hasOnboarded': false, // no sync or plugins on opening
      };
      final rows =
          await readEntries(now.subtract(const Duration(days: 400)), now);
      await glance.update(rows, FoodRules({}), now);
    });

    Future<void> settle() async {
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: [getAppColors(
            brightness: Brightness.light,
            themeData: ThemeData(),
            accentColor: Colors.teal)]),
        home: KerbHubPage(
            dashboard: true, update: () async => updates++)));
    await settle();
    expect(tester.takeException(), isNull);
    expect(find.byType(WantsCard), findsOneWidget);
    expect(find.text('£42.00'), findsWidgets);
    expect(find.text('When do you get paid?'), findsOneWidget);

    await tester.ensureVisible(find.text('Skip'));
    await tester.tap(find.text('Skip'));
    await settle();
    expect(find.text('When do you get paid?'), findsNothing);
    expect(find.byType(NextStepCard), findsOneWidget);

    await tester.ensureVisible(find.text('Category 3 · Likely want').first);
    await tester.tap(find.text('Category 3 · Likely want').first);
    await settle();
    expect(find.byType(SortSheet), findsOneWidget);
    await tester.tap(find.text('Need').last);
    await settle();
    expect(find.descendant(
            of: find.byType(RecentCard),
            matching: find.text('Category 3 · Need')),
        findsNWidgets(2));
    expect(await KerbStore.instance.getJson(choicesKey),
        {'fake clothes': 'need'});

    // Regression: pulling down did nothing, as Cashew's own only works with
    // a Google login.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
    await settle();
    await tester.fling(
        find.byType(CustomScrollView), const Offset(0, 400), 1000);
    await settle();
    expect(updates, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
