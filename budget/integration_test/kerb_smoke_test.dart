// Simulator walkthrough with FAKE data only (no real Monzo, no real money).
//
// Runs the real app (real database, Keychain-free fake Monzo over a mock
// HTTP client), walks first-run setup, imports ~6 months of invented
// transactions through the real sync path, and screenshots each Kerb screen.
// Run in CI by .github/workflows/simulator.yml:
//   flutter drive --driver=test_driver/integration_test.dart \
//     --target=integration_test/kerb_smoke_test.dart -d <simulator>

import 'dart:ui' as ui;

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_page.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/emergency/emergency.dart';
import 'package:budget/kerb/emergency/emergency_page.dart';
import 'package:budget/kerb/food/food_app.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/cashew_monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_service.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/kerb/monzo/fake_monzo.dart';

final List<String> problems = [];

/// Invented account holder: transfers to this name are moves between their
/// own accounts, not spending.
const String fakeOwnerName = "Testy Mcfakeface";
const PaydaySettings fakePayday = PaydaySettings(expectedIncome: 1500);
bool earlyPaySeeded = false;

/// Invented history: ~6 months of typical UK spending. Every name and
/// amount here is made up.
void seed(FakeMonzo fake) {
  final DateTime end = fake.now;
  DateTime day = DateTime.utc(end.year, end.month, end.day)
      .subtract(const Duration(days: 180));
  int n = 0;
  void add(DateTime t, int pence, String merchant, String category,
      {Map<String, dynamic>? metadata,
      String? decline,
      bool income = false,
      bool transfer = false}) {
    if (!t.isBefore(end)) return;
    n++;
    fake.addTx(fakeTx(
      "tx_FAKE${n.toString().padLeft(5, "0")}",
      t,
      pence,
      merchant:
          income || transfer || metadata != null ? null : merchant,
      description: merchant.toUpperCase(),
      category: category,
      metadata: metadata,
      declineReason: decline,
      counterparty: income || transfer ? {"name": merchant} : null,
    ));
  }

  while (day.isBefore(end)) {
    final int d = day.difference(DateTime.utc(2000)).inDays;
    if (day.day == 28) {
      add(day.add(const Duration(hours: 7)), 150000, "Fake Employer Ltd",
          "income", income: true);
      add(day.add(const Duration(hours: 9)), -10000, "pot_FAKE1", "savings",
          metadata: {"pot_id": "pot_FAKE1"});
    }
    if (day.day == 1) {
      add(day.add(const Duration(hours: 9)), -45000, "Fake Landlord",
          "transfers", transfer: true);
      add(day.add(const Duration(hours: 10)), -20000, fakeOwnerName,
          "transfers", transfer: true);
    }
    if (day.day == 15) {
      add(day.add(const Duration(hours: 12)), 2000, "Fake Friend", "transfers",
          transfer: true);
    }
    if (day.day == 3) {
      add(day.add(const Duration(hours: 6)), -1099, "Netflix", "entertainment");
    }
    if (day.day == 12) {
      add(day.add(const Duration(hours: 6)), -2500, "Fake Gym", "personal_care");
    }
    if (d % 2 == 0) {
      add(day.add(const Duration(hours: 8)), -340, "Greggs", "eating_out");
    }
    if (d % 5 == 0) {
      add(day.add(const Duration(hours: 20)), -1850, "Uber Eats", "eating_out");
    }
    if (d % 7 == 3) {
      add(day.add(const Duration(hours: 18)), -2240, "Tesco", "groceries");
    }
    if (d % 4 == 1) {
      add(day.add(const Duration(hours: 23)), -1260, "Uber", "transport");
    }
    if (d % 9 == 2) {
      add(day.add(const Duration(hours: 14)), -1599, "Amazon", "shopping");
    }
    if (d % 30 == 7) {
      add(day.add(const Duration(hours: 13)), -999, "Steam", "entertainment",
          decline: "INSUFFICIENT_FUNDS");
    }
    day = day.add(const Duration(days: 1));
  }

  // The next pay lands early (as before Christmas): 3 days ago, when that is
  // within the 10 days before the scheduled payday.
  final DateTime earlyPay = end.subtract(const Duration(days: 3));
  final DateTime scheduled = nextPayday(fakePayday, DateTime.now());
  final int before = daysBetween(dateOnly(earlyPay.toLocal()), scheduled);
  earlyPaySeeded = before > 0 && before <= earlyPayWindowDays;
  if (earlyPaySeeded) {
    add(earlyPay, 150000, "Fake Employer Ltd", "income", income: true);
  }
}

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> settle(WidgetTester tester, [int seconds = 2]) async {
    for (int i = 0; i < seconds * 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shot(WidgetTester tester, String name) async {
    await settle(tester, 1);
    // Capture Flutter's own layer tree: the native screenshot path on the
    // simulator only returned the launch screen.
    try {
      final RenderView view = tester.binding.renderViews.first;
      final OffsetLayer layer = view.debugLayer! as OffsetLayer;
      final List<int>? bytes = await tester.runAsync(() async {
        // The root layer already scales by the device pixel ratio, so the
        // bounds are physical pixels and no extra ratio is applied.
        final ui.Image image = await layer.toImage(
            Offset.zero & (view.size * view.flutterView.devicePixelRatio),
            pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List().toList();
      });
      binding.reportData ??= <String, dynamic>{};
      (binding.reportData!['screenshots'] ??= <dynamic>[]) as List<dynamic>;
      (binding.reportData!['screenshots'] as List<dynamic>)
          .add(<String, dynamic>{'screenshotName': name, 'bytes': bytes});
    } catch (e) {
      problems.add("screenshot $name failed: $e");
    }
  }

  Future<bool> tapText(WidgetTester tester, String text) async {
    Finder f = find.text(text);
    if (f.evaluate().isEmpty) {
      final Finder scrollables = find.byType(Scrollable);
      if (scrollables.evaluate().isNotEmpty) {
        try {
          await tester.scrollUntilVisible(f, 300,
              scrollable: scrollables.first, maxScrolls: 15);
        } catch (_) {}
      }
    }
    f = find.text(text);
    if (f.evaluate().isEmpty) {
      problems.add("could not find \"$text\"");
      return false;
    }
    await tester.tap(f.first, warnIfMissed: false);
    await settle(tester);
    return true;
  }

  testWidgets("Kerb walkthrough with fake Monzo data", (tester) async {
    final FakeMonzo fake = FakeMonzo(now: DateTime.now().toUtc());
    fake.accounts.first["owners"] = [
      {"user_id": fakeUserId, "preferred_name": fakeOwnerName}
    ];
    fake.balancePence = 145000;
    seed(fake);
    final InMemorySecretStore secrets = InMemorySecretStore();
    await fake.connect(secrets);
    final MonzoApiClient api = MonzoApiClient(
        httpClient: fake.client, secrets: secrets, now: () => DateTime.now());
    final MonzoService service = MonzoService(
      api: api,
      sync: MonzoSync(
        api: api,
        ledger: const CashewMonzoLedger(),
        categoriser: MerchantCategoriser(KerbStore.instance),
      ),
      launcher: (_) async => true,
      pollInterval: const Duration(milliseconds: 200),
    );
    monzoServiceForTesting = service;

    app.main();
    await settle(tester, 8);
    await shot(tester, "01-first-screen");

    // First-run setup: welcome -> Monzo (skip) -> payday (skip) -> food -> goal.
    await tapText(tester, "Get started");
    await shot(tester, "02-connect-monzo");
    await tapText(tester, "Skip for now");
    await shot(tester, "03-payday-step");
    await tapText(tester, "Skip for now");
    await shot(tester, "04-food-step");
    await tapText(tester, "Continue");
    await shot(tester, "05-goal-step");
    await tester.enterText(find.byType(TextField).first, "2000");
    await tapText(tester, "Open Kerb");
    await settle(tester, 4);
    await shot(tester, "06-kerb-tab-empty");

    // Payday on the 28th with invented expected pay, then the fake Monzo
    // approval and full-history import through the real sync code.
    await PaydayStore().save(fakePayday);
    final bool imported = await tester.runAsync(
            () => service.waitForApprovalAndImport()) ??
        false;
    if (!imported) problems.add("fake Monzo import did not run");
    problems.add("monzo status after import: ${service.status.value.phase.name}, "
        "imported ${service.status.value.importedCount}, "
        "message: ${service.status.value.message}");
    await settle(tester, 4);
    await shot(tester, "07-kerb-tab-after-sync");
    try {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    } catch (_) {}
    await shot(tester, "08-kerb-tab-scrolled");
    try {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
    } catch (_) {}
    await shot(tester, "09-kerb-tab-bottom");

    // What the app really stored: which category each fake payee went to,
    // and the budget the card is drawn from.
    final List<TransactionCategory> cats =
        await database.getAllCategories(includeSubCategories: true);
    final Map<String, String> catNames = {
      for (final c in cats) c.categoryPk: c.name
    };
    for (final (String payee, String expected) in [
      ("Fake Landlord", "Transfers"),
      ("Fake Friend", "Transfers"),
      (fakeOwnerName, catNames["0"] ?? "balance correction (0)"),
    ]) {
      final List<Transaction> rows = await (database
              .select(database.transactions)
            ..where((t) => t.name.equals(payee)))
          .get();
      final Set<String?> got = {for (final t in rows) catNames[t.categoryFk]};
      problems.add("$payee: ${rows.length} rows in $got");
      expect(rows, isNotEmpty, reason: payee);
      expect(got, {expected}, reason: payee);
    }
    Future<SafeToSpend> budgetNow() async =>
        (await loadSafeToSpend(txns: const DbKerbSources()))!;
    final SafeToSpend b = await budgetNow();
    problems.add("early pay seeded: $earlyPaySeeded; period "
        "${isoDate(b.period.start)} to ${isoDate(b.period.end)}; budget "
        "${b.budget.toStringAsFixed(2)}, spent ${b.spent.toStringAsFixed(2)}, "
        "safe today ${b.safeToSpendToday}, "
        "limited by balance: ${b.limitedByBalance}");
    expect(b.isOverspent, isFalse);
    expect(b.safeToSpendToday, greaterThan(0));
    if (earlyPaySeeded) {
      expect(b.period.start,
          dateOnly(DateTime.now().subtract(const Duration(days: 3))));
    }

    // Review: transfers should be listed as "Transfers".
    if (await tapText(tester, "Review")) {
      await shot(tester, "10-review");
      await tapText(tester, "Categories");
      try {
        await tester.scrollUntilVisible(find.text("Transfers"), 200,
            scrollable: find.byType(Scrollable).first, maxScrolls: 15);
      } catch (_) {
        problems.add("Transfers not visible in Review > Categories");
      }
      await shot(tester, "11-review-categories");
      await tapText(tester, "Transfers");
      await shot(tester, "12-review-transfers");
      await tester.pageBack();
      await settle(tester);
      await tester.pageBack();
      await settle(tester);
    }

    // Almost nothing left in the account: safe to spend must follow it down.
    fake.balancePence = 5000;
    await tester.runAsync(() => service.syncNow());
    await settle(tester, 4);
    final SafeToSpend low = await budgetNow();
    problems.add("low balance: safe today ${low.safeToSpendToday}, "
        "limited by balance: ${low.limitedByBalance}");
    expect(low.safeToSpendToday, lessThan(b.safeToSpendToday));
    expect(low.limitedByBalance, isTrue);
    await shot(tester, "13-low-balance");

    // Feature: bills before payday and the emergency fund (invented data).
    Future<void> showCard(Type card, String name) async {
      try {
        // Back to the top first: the search below only scrolls down.
        for (int i = 0; i < 4; i++) {
          await tester.drag(
              find.byType(Scrollable).first, const Offset(0, 700),
              warnIfMissed: false);
          await settle(tester, 1);
        }
        await tester.scrollUntilVisible(find.byType(card), 200,
            scrollable: find.byType(Scrollable).first, maxScrolls: 20);
        await tester.ensureVisible(find.byType(card));
      } catch (e) {
        problems.add("$name: card not found: $e");
      }
      await shot(tester, name);
    }

    fake.balancePence = 145000;
    final DateTime today = dateOnly(DateTime.now());
    // Pick a rent day whose working-day due date is 5+ days off, so the
    // fake payment on the 1st can't already have settled it.
    int day(int ahead) => addDays(today, ahead).day;
    final BillsStore bills = BillsStore();
    await bills.put(Bill(
        id: "f1",
        name: "Fake rent",
        pence: 45000,
        day: day(9),
        keyword: "fake landlord"));
    await bills.put(Bill(
        id: "f2",
        name: "Fake phone",
        pence: 2000,
        schedule: BillSchedule.weekly,
        anchor: addDays(today, 2)));
    await bills.put(Bill(
        id: "f3",
        name: "Fake lunch club",
        pence: 340,
        schedule: BillSchedule.fourWeekly,
        anchor: addDays(today, -1),
        keyword: "greggs"));
    await FundSettings.save(
        KerbStore.instance, const FundSettings(target: 300000, other: 25000));
    await tester.runAsync(() => service.syncNow());
    await tester.runAsync(() => foodMonitor.refresh());
    await tester.runAsync(() => savings.refreshPots());
    await settle(tester, 4);
    final SafeToSpend withBills = await budgetNow();
    problems.add("bills: unpaid ${savings.bills?.unpaidPence}p "
        "(${savings.bills?.unpaid.map((d) => "${d.bill.name} ${isoDate(d.due)}").join(", ")}), "
        "paid ${savings.bills?.dues.where((d) => d.paid).map((d) => "${d.bill.name} ${isoDate(d.due)}").join(", ")}, "
        "detected ${savings.forecast?.unpaid}p, held ${savings.forecast?.billsHeld}p; "
        "safe today ${withBills.safeToSpendToday} (was ${b.safeToSpendToday}); "
        "shortfall ${savings.shortfall?.pence}");
    problems.add("fund: saved ${savings.fund?.saved}p, left "
        "${savings.fund?.left}p, pace ${savings.fund?.pace.perMonth}p over "
        "${savings.fund?.pace.months} months, estimate ${savings.fund?.estimate}");
    expect(withBills.safeToSpendToday, lessThan(b.safeToSpendToday));
    expect(savings.shortfall, isNull);
    await showCard(KerbBillsCard, "20-bills-card");
    await showCard(KerbFundCard, "21-fund-card");
    if (await tapText(tester, "Emergency fund")) {
      await shot(tester, "22-fund-page");
      await tester.pageBack();
      await settle(tester);
    }

    fake.balancePence = 5000;
    await tester.runAsync(() => service.syncNow());
    await tester.runAsync(() => foodMonitor.refresh());
    await settle(tester, 4);
    problems.add("low balance shortfall: ${savings.shortfall?.pence}p, first "
        "${savings.shortfall?.first.bill.name}");
    expect(savings.shortfall, isNotNull);
    await showCard(KerbBillsCard, "23-bills-shortfall");
    await tester.tap(find.text("Bills before payday"), warnIfMissed: false);
    await settle(tester);
    await shot(tester, "24-bills-page");
    await tester.tap(find.byKey(const ValueKey("kerbAddBill")),
        warnIfMissed: false);
    await settle(tester);
    await shot(tester, "25-bill-editor");

    // Surface any Flutter errors (overflows, exceptions) in the log.
    final dynamic exception = tester.takeException();
    if (exception != null) problems.add("exception: $exception");
    // ignore: avoid_print
    print("KERB-SMOKE-REPORT\n${problems.join("\n")}\nKERB-SMOKE-END");
  });
}
