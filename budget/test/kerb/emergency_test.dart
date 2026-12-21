// Fake names and amounts only.
import 'package:budget/kerb/emergency/emergency.dart';
import 'package:budget/kerb/emergency/emergency_page.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/savings/savings_math.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2027, 1, 15, 12);
String money(int p) => formatGbpCompact(p / 100);
Entry e(DateTime d, int pence) => Entry(d, "Fake", "Other", pence);
MonzoPot pot(String id, int pence, {bool deleted = false}) =>
    MonzoPot(id: id, name: "Pot $id", balancePence: pence, deleted: deleted);

FundProgress progress(
        {int target = 100000,
        int other = 0,
        Set<String>? ids,
        List<MonzoPot>? pots = const [],
        Pace pace = const Pace(0, 0)}) =>
    FundProgress(FundSettings(target: target, other: other, potIds: ids), pots,
        pace, now);

void main() {
  group("progress", () {
    final List<MonzoPot> pots = [
      pot("a", 20000),
      pot("b", 5000),
      pot("old", 70000, deleted: true)
    ];

    test("active pots plus other savings; deleted pots ignored", () {
      final FundProgress f = progress(other: 1000, pots: pots);
      expect(f.saved, 26000);
      expect(f.left, 74000);
      expect(f.fraction, 0.26);
    });

    test("only the chosen pots, never a deleted one", () {
      expect(progress(ids: {"b", "old"}, pots: pots).saved, 5000);
      expect(progress(ids: {}, pots: pots).saved, 0);
    });

    test("unknown pots count as nothing and say so", () {
      final FundProgress f = progress(other: 1000, pots: null);
      expect(f.saved, 1000);
      expect(f.potsKnown, isFalse);
    });

    test("the general goal only gets what the fund doesn't need", () {
      expect(progress(pots: pots).potsUsed, 25000);
      expect(progress(target: 22000, other: 2000, pots: pots).potsUsed, 20000);
      expect(progress(target: 1000, other: 2000, pots: pots).potsUsed, 0);
    });
  });

  group("pace", () {
    test("averages the last 3 complete months, not this one", () {
      final Pace p = Pace.from([
        e(DateTime(2026, 9, 30, 23, 59), 999999),
        e(DateTime(2026, 10, 1), 30000),
        e(DateTime(2026, 11, 30, 23, 59), -3000),
        e(DateTime(2026, 12, 31, 23, 59), 6000),
        e(DateTime(2027, 1, 1), -500000),
      ], now);
      expect(p.months, 3);
      expect(p.perMonth, 11000);
    });

    test("a month only partly in the history doesn't count", () {
      final Pace p = Pace.from(
          [e(DateTime(2026, 11, 20), 90000), e(DateTime(2026, 12, 5), 4000)],
          now);
      expect(p.months, 1);
      expect(p.perMonth, 4000);
      expect(Pace.from([e(DateTime(2026, 12, 2), 1)], now).months, 0);
      expect(Pace.from(const [], now).months, 0);
    });
  });

  group("date", () {
    test("from the surplus, rounded up to whole months", () {
      final FundProgress f =
          progress(target: 100000, other: 10000, pace: const Pace(30000, 3));
      expect(f.estimate, DateTime(2027, 4));
      expect(f.outlook(money), "Around April 2027 at £300 a month");
      expect(progress(target: 90001, pace: const Pace(30000, 3)).estimate,
          DateTime(2027, 5));
      expect(progress(target: 360000, pace: const Pace(30000, 3)).estimate,
          DateTime(2028, 1));
    });

    test("no date when nothing is kept, or it would take forever", () {
      for (final int perMonth in [0, -500, 1]) {
        final FundProgress f = progress(pace: Pace(perMonth, 3));
        expect(f.estimate, isNull);
        expect(f.outlook(money), "Not on track at your current pace");
      }
    });

    test("no history is not the same as not on track", () {
      expect(progress().outlook(money), contains("one full month"));
    });

    test("full", () {
      final FundProgress f =
          progress(target: 1000, other: 1500, pace: const Pace(-1, 3));
      expect(f.full, isTrue);
      expect(f.estimate, isNull);
      expect(f.outlook(money), "Emergency fund full");
    });
  });

  test("payday money goes to the fund until it's full", () {
    final PayPlan plan = PayPlan(
        period: DateRange(DateTime(2027, 1, 28), DateTime(2027, 2, 26)),
        income: 20000,
        bills: 0,
        subscriptions: 0,
        reserve: 0,
        caps: 0,
        weekly: 0,
        everydayCycles: 1);
    String say(int left) =>
        paydayMessage(plan, formatGbpCompact, fundLeft: left);
    expect(say(50000), startsWith("Move £200 to your emergency fund now."));
    expect(
        say(5000),
        startsWith(
            "Move £200 to savings (£50 of it fills your emergency fund) now."));
    expect(say(0), startsWith("Move £200 to savings now."));
  });

  testWidgets("set a target, untick a pot, then remove it", (tester) async {
    final InMemoryKerbStore store = InMemoryKerbStore();
    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: FundEditor(
                  key: UniqueKey(),
                  store: store,
                  pots: [pot("a", 20000), pot("b", 5000)]))));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    expect(find.text("Enter a target, e.g. 1000."), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey("fundTarget")), "1000");
    await tester.enterText(find.byKey(const ValueKey("fundOther")), "12.50");
    await tester.tap(find.text("Pot b"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    final FundSettings f = (await FundSettings.load(store))!;
    expect((f.target, f.other), (100000, 1250));
    expect(f.potIds, {"a"});

    await open();
    expect(find.text("1000.00"), findsOneWidget);
    await tester.tap(find.text("Remove emergency fund"));
    await tester.pumpAndSettle();
    expect(await FundSettings.load(store), isNull);
  });

  testWidgets("card shows progress, pace and date", (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: FundCard(
                fund: progress(
                    pots: [pot("a", 25000)], pace: const Pace(25000, 3))))));
    expect(find.text("£250 of £1,000"), findsOneWidget);
    expect(find.text("£750 left to save"), findsOneWidget);
    expect(find.text("Around April 2027 at £250 a month"), findsOneWidget);
  });
}
