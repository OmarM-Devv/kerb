import 'package:budget/kerb/caps/caps_body.dart';
import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final DateTime now = DateTime(2025, 12, 10, 12);
  late InMemoryKerbStore store;
  late InMemoryKerbData data;
  late int permissionRequests;

  setUp(() {
    store = InMemoryKerbStore();
    permissionRequests = 0;
    data = InMemoryKerbData(categories: const [
      CategoryInfo(pk: "dining", name: "Eating out", colourHex: "0xff4caf50"),
      CategoryInfo(pk: "groceries", name: "Groceries", order: 1),
    ]);
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CapsBody(
            store: store,
            txns: data,
            categories: data,
            clock: () => now,
            onFirstCapSaved: () async => permissionRequests++,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('lists categories with cap progress and state', (tester) async {
    await CapsStore(store).setCap(const CategoryCap(
        categoryPk: "dining", limit: 50, period: CapPeriod.weekly));
    data.txns.add(KerbTxn(
        id: "1",
        amount: -45,
        date: DateTime(2025, 12, 9),
        categoryPk: "dining"));
    await pump(tester);

    expect(find.text("Eating out"), findsOneWidget);
    expect(find.text("90% used"), findsOneWidget);
    expect(find.textContaining("£45.00 / £50.00 this week"), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text("No cap"), findsOneWidget); // Groceries

    // Live update: another purchase takes it over the cap.
    data.add(KerbTxn(
        id: "2",
        amount: -8.5,
        date: DateTime(2025, 12, 10),
        categoryPk: "dining"));
    await tester.pumpAndSettle();
    expect(find.text("Over by £3.50"), findsOneWidget);
  });

  testWidgets('setting the first cap saves it and asks for notifications',
      (tester) async {
    await pump(tester);
    await tester.tap(find.text("Groceries"));
    await tester.pumpAndSettle();
    expect(find.text("Cap for Groceries"), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey("capAmount")), "120");
    await tester.tap(find.byKey(const ValueKey("period-monthly")));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey("saveCap")));
    await tester.pumpAndSettle();

    final List<CategoryCap> caps = await CapsStore(store).loadCaps();
    expect(caps.single.categoryPk, "groceries");
    expect(caps.single.limit, 120);
    expect(caps.single.period, CapPeriod.monthly);
    expect(permissionRequests, 1);
    expect(find.text("£120.00 left"), findsOneWidget);
  });

  testWidgets('an invalid amount is rejected; a cap can be removed',
      (tester) async {
    await CapsStore(store).setCap(const CategoryCap(
        categoryPk: "dining", limit: 50, period: CapPeriod.weekly));
    await pump(tester);

    await tester.tap(find.text("Eating out"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey("capAmount")), "abc");
    await tester.tap(find.byKey(const ValueKey("saveCap")));
    await tester.pumpAndSettle();
    expect(find.text("Enter an amount, e.g. 50"), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey("removeCap")));
    await tester.pumpAndSettle();
    expect(await CapsStore(store).loadCaps(), isEmpty);
    expect(find.text("No cap"), findsNWidgets(2));
    expect(permissionRequests, 0);
  });
}
