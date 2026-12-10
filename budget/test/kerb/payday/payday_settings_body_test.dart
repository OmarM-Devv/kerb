import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_settings_body.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late InMemoryKerbStore store;
  // Mon 1 Dec 2025.
  final DateTime now = DateTime(2025, 12, 1, 9);

  setUp(() => store = InMemoryKerbStore());

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PaydaySettingsBody(store: store, clock: () => now),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final Finder f = find.byKey(ValueKey(key));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  testWidgets('defaults, preview and saving every change', (tester) async {
    await pump(tester);
    // Defaults: 28th, weekend -> Friday on, overtime not counted.
    expect(find.text("28th"), findsOneWidget);
    expect(
        tester
            .widget<SwitchListTile>(
                find.byKey(const ValueKey("weekendToPreviousFriday")))
            .value,
        isTrue);
    expect(
        tester
            .widget<SwitchListTile>(find.byKey(const ValueKey("countOvertime")))
            .value,
        isFalse);
    expect(find.textContaining("This pay period: Fri 28 Nov to Tue 23 Dec"),
        findsOneWidget);
    expect(find.textContaining("Next payday: Wed 24 Dec (23 days left"),
        findsOneWidget);

    final Finder income = find.byKey(const ValueKey("expectedIncome"));
    await tester.ensureVisible(income);
    await tester.enterText(income, "1,500");
    await tester.enterText(find.byKey(const ValueKey("setAside")), "300");
    await tester.enterText(
        find.byKey(const ValueKey("expectedOvertime")), "250.50");
    await tester.pumpAndSettle();
    await tapKey(tester, "countOvertime");

    PaydaySettings saved = (await PaydayStore(store).load())!;
    expect(saved.expectedIncome, 1500);
    expect(saved.setAside, 300);
    expect(saved.expectedOvertime, 250.5);
    expect(saved.countOvertime, isTrue);
    expect(saved.isConfigured, isTrue);
    expect(find.text("Spendable each period: £1,450.50"), findsOneWidget);

    await tapKey(tester, "rule-lastWorkingDay");
    saved = (await PaydayStore(store).load())!;
    expect(saved.rule, PaydayRule.lastWorkingDay);
    // No weekend option for "last working day"; it's built in.
    expect(find.byKey(const ValueKey("weekendToPreviousFriday")), findsNothing);
    expect(find.textContaining("This pay period: Fri 28 Nov to Tue 30 Dec"),
        findsOneWidget);
  });

  testWidgets('4-weekly asks for a recent payday', (tester) async {
    await pump(tester);
    await tapKey(tester, "rule-fourWeekly");
    expect(find.text("Choose a recent payday to see your pay periods."),
        findsOneWidget);
    expect((await PaydayStore(store).load())!.isValid, isFalse);
  });

  testWidgets('loads saved settings', (tester) async {
    await PaydayStore(store).save(PaydaySettings(
        rule: PaydayRule.fourWeekly,
        anchorDate: DateTime(2025, 11, 21),
        expectedIncome: 1200));
    await pump(tester);
    expect(find.text("Fri 21 Nov 2025"), findsOneWidget);
    expect(find.text("1200.00"), findsOneWidget);
    expect(find.textContaining("Next payday: Fri 19 Dec"), findsOneWidget);
  });
}
