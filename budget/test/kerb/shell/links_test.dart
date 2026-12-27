// Links from outside the app: kerb://add, Cashew's own links, and hostile ones.

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/kerb_links.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/pages/addTransactionPage.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/upcomingTransactionsFunctions.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/selectAmount.dart';
import 'package:budget/widgets/util/appLinks.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shell_harness.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  // There are no tabs in these tests, only a page to come back to.
  kerbScreensReady = () => true;

  group('reading a link', () {
    test('a value with a % in it survives', () {
      expect(parseAppLink(Uri.parse('kerb://add?title=50%25%20off&amount=2')),
          {'title': '50% off', 'amount': '2'});
    });
    test('amounts', () {
      double of(String s) => getAmountFromParams({'amount': s});
      expect(of('3.50'), 3.5);
      expect(of('-3.50'), -3.5);
      expect(of('£1,234.50'), 1234.5);
      for (final String bad in [
        '', 'abc', 'NaN', 'Infinity', '-Infinity', '1e400', '1e12' //
      ]) {
        expect(of(bad), 0, reason: bad);
      }
      expect(getAmountFromParams({}), 0);
    });
  });

  if (whyNoSqlite() case final String why) {
    test('links on a real database', () {}, skip: why);
    return;
  }

  Future<void> open(WidgetTester tester) async {
    phoneSize(tester);
    await tester.runAsync(startShell);
    await tester.pumpWidget(shellApp(const Text('home')));
    await settle(tester);
  }

  Future<void> follow(WidgetTester tester, String link) async {
    // The throttle that drops a link sent twice in a row uses real time.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)));
    executeAppLink(navigatorKey.currentContext, Uri.parse(link));
    await settle(tester);
  }

  Future<List<Transaction>> rows(WidgetTester tester) async =>
      (await tester.runAsync(
          () => database.select(database.transactions).get()))!;

  testWidgets('kerb://add with a category: amount, then Add', (tester) async {
    await open(tester);
    await follow(tester, 'kerb://add?category=1');
    expect(find.byType(AddTransactionPage), findsOneWidget);
    expect(find.byType(SelectTitle), findsNothing);
    expect(find.byType(SelectAmount), findsOneWidget);
    for (final String key in ['3', '.', '5']) {
      await tester.tap(find.descendant(
          of: find.byType(SelectAmount), matching: find.text(key)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await settle(tester, 4);
    final Finder add = find.descendant(
        of: find.byType(SelectAmount), matching: find.text('Add Transaction'))
        .last; // the disabled one is still fading out
    // A second tap while the first is still saving.
    final VoidCallback tap =
        tester.widget<SelectAmount>(find.byType(SelectAmount)).next!;
    await tester.tap(add);
    tap();
    await settle(tester, 20);
    final List<Transaction> saved = await rows(tester);
    expect(saved, hasLength(1));
    expect(saved.single.amount, -3.5);
    expect(saved.single.income, false);
    expect(saved.single.categoryFk, '1');
    // Only the sheet and the page have closed.
    expect(find.text('home'), findsOneWidget);
    expect(find.byType(AddTransactionPage), findsNothing);
    await finish(tester);
  });

  testWidgets('kerb://add without a category asks for one first',
      (tester) async {
    await open(tester);
    await follow(tester, 'kerb://add?category=&amount=400');
    expect(find.byType(SelectCategoryWithIncomeExpenseSelector), findsOneWidget);
    expect(await rows(tester), isEmpty);
    await finish(tester);
  });

  testWidgets('a link can fill the form in but never save', (tester) async {
    await open(tester);
    for (final String link in [
      'kerb://x/addTransaction?amount=-500&category=Shopping&title=Prize',
      'kerb://add?category=1&amount=500',
    ]) {
      await follow(tester, link);
      expect(find.byType(AddTransactionPage), findsWidgets, reason: link);
      expect(await rows(tester), isEmpty, reason: link);
    }
    await finish(tester);
  });

  testWidgets('a list of payments is asked about first', (tester) async {
    await open(tester);
    await follow(
        tester,
        'kerb://x/addTransaction?JSON=' +
            Uri.encodeQueryComponent('{"transactions":['
                '{"amount":"-5","category":"Shopping","title":"One"},'
                '{"amount":"-6","category":"Shopping","title":"Two"}]}'));
    expect(find.text('Add 2 payments?'), findsOneWidget);
    expect(await rows(tester), isEmpty);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(await rows(tester), isEmpty);
    await finish(tester);
  });

  testWidgets('a badly encoded link says so instead of vanishing',
      (tester) async {
    await open(tester);
    await follow(tester, 'kerb://x/addTransaction?title=%E0%A4%A');
    expect(tester.takeException(), isNull);
    expect(find.text("That link didn't work"), findsOneWidget);
    // The message slides away before the page goes.
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await finish(tester);
  });

  testWidgets('the link that opened the app runs once', (tester) async {
    // As the iOS plugin does: it answers getInitialLink and also sends the
    // same link down the stream.
    const String link = 'kerb://somewhere-unknown';
    const codec = StandardMethodCodec();
    mockChannel('com.llfbandit.app_links/messages', (c) => link);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.llfbandit.app_links/events'), (c) async {
      if (c.method == 'listen') {
        Future<void>.delayed(Duration.zero, () {
          binding.defaultBinaryMessenger.handlePlatformMessage(
              'com.llfbandit.app_links/events',
              codec.encodeSuccessEnvelope(link),
              (_) {});
        });
      }
      return null;
    });
    final List<String> seen = [];
    final before = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {
      if (m != null && m.contains('unhandled link')) seen.add(m);
    };
    await tester.runAsync(startShell);
    await tester.pumpWidget(const InitializeAppLinks(child: SizedBox()));
    await settle(tester);
    debugPrint = before;
    expect(seen, hasLength(1));
    await finish(tester);
  });

  // Not a link, but the other way a payment gets in unasked.
  group('planned payments', () {
    Future<void> plan(String wallet) => database
        .into(database.transactions)
        .insert(TransactionsCompanion.insert(
            name: 'Netflix',
            amount: -10.99,
            note: '',
            categoryFk: '3',
            walletFk: Value(wallet),
            dateCreated: Value(DateTime.now().subtract(const Duration(days: 1))),
            paid: const Value(false),
            type: const Value(TransactionSpecialType.upcoming)));

    test('paid on the day without Monzo; left for the real one with it',
        () async {
      await startShell();
      await plan('0');
      final store = KerbStore.instance;
      final MonzoSyncState state = await MonzoSyncState.load(store);
      state.approvedAt = DateTime.now();
      await state.save(store);
      await markUpcomingAsPaid();
      expect((await database.select(database.transactions).getSingle()).paid,
          false);
      state.approvedAt = null;
      await state.save(store);
      await markUpcomingAsPaid();
      expect((await database.select(database.transactions).getSingle()).paid,
          true);
      await database.close();
    });
  });
}
