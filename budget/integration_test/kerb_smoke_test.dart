// Simulator walkthrough with FAKE data only (no real Monzo, no real money).
//
// Runs the real app (real database, Keychain-free fake Monzo over a mock
// HTTP client), walks first-run setup, imports ~6 months of invented
// transactions through the real sync path, and screenshots each Kerb screen.
// Run in CI by .github/workflows/simulator.yml:
//   flutter drive --driver=test_driver/integration_test.dart \
//     --target=integration_test/kerb_smoke_test.dart -d <simulator>

import 'dart:ui' as ui;

import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/cashew_monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/kerb/monzo/fake_monzo.dart';

final List<String> problems = [];

/// Invented history: ~6 months of typical UK spending. Every name and
/// amount here is made up.
void seed(FakeMonzo fake) {
  final DateTime end = fake.now;
  DateTime day = DateTime.utc(end.year, end.month, end.day)
      .subtract(const Duration(days: 180));
  int n = 0;
  void add(DateTime t, int pence, String merchant, String category,
      {Map<String, dynamic>? metadata, String? decline, bool income = false}) {
    if (!t.isBefore(end)) return;
    n++;
    fake.addTx(fakeTx(
      "tx_FAKE${n.toString().padLeft(5, "0")}",
      t,
      pence,
      merchant: income || metadata != null ? null : merchant,
      description: merchant.toUpperCase(),
      category: category,
      metadata: metadata,
      declineReason: decline,
      counterparty: income ? {"name": merchant} : null,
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
    await PaydayStore().save(const PaydaySettings(expectedIncome: 1500));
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

    for (final String label in ["Review", "Transactions", "Home"]) {
      // Only record what is reachable; failures are listed, not fatal.
      if (find.text(label).evaluate().isNotEmpty) {
        await tapText(tester, label);
        await shot(tester, "10-${label.toLowerCase()}");
        break;
      }
    }

    // Surface any Flutter errors (overflows, exceptions) in the log.
    final dynamic exception = tester.takeException();
    if (exception != null) problems.add("exception: $exception");
    // ignore: avoid_print
    print("KERB-SMOKE-REPORT\n${problems.join("\n")}\nKERB-SMOKE-END");
  });
}
