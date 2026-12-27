import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/setup_view.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/kerb/shortcuts/tap_log.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_harness.dart';

const PaydaySettings payday = PaydaySettings(expectedIncome: 1000);

void main() {
  setUpAll(loadFonts);

  test('the next step: most useful first, one at a time, then none', () async {
    final InMemoryKerbStore store = InMemoryKerbStore();
    Future<SetupStep?> next([MonzoPhase bank = MonzoPhase.connected]) async =>
        nextSetupStep(await SetupFacts.load(store, now), bank);

    expect(await next(), SetupStep.payday);
    // A payday without the pay gives no figure, so it isn't done.
    await PaydayStore(store).save(const PaydaySettings());
    expect(await next(), SetupStep.payday);
    await PaydayStore(store).save(payday);
    expect(await next(MonzoPhase.notSetUp), SetupStep.bank);
    expect(await next(MonzoPhase.waitingForApproval), SetupStep.bank);
    expect(await next(MonzoPhase.needsReconnect), SetupStep.bills);
    await BillsStore(store).put(const Bill(id: 'a', name: 'Rent', pence: 100));
    expect(await next(), SetupStep.applePay);
    await TapLog.add(store, 'pk', (pence: 1, merchant: 'Fake', time: now));
    expect(await next(), isNull);
  });

  test('skipping is for good, and is kept in a backup', () async {
    final InMemoryKerbStore store = InMemoryKerbStore();
    for (final SetupStep step in SetupStep.values) {
      expect(
          nextSetupStep(
              await SetupFacts.load(store, now), MonzoPhase.notSetUp),
          step);
      await SetupFacts.skip(store, step);
    }
    final InMemoryKerbStore restored = InMemoryKerbStore();
    await applyKerbState(restored, await encodeKerbState(store));
    expect(
        nextSetupStep(
            await SetupFacts.load(restored, now), MonzoPhase.notSetUp),
        isNull);
  });

  Future<List<SettingsPage>> pumpList(WidgetTester tester, SetupFacts facts,
      {MonzoPhase bank = MonzoPhase.connected,
      double scale = 1,
      Size size = const Size(390, 844)}) async {
    final List<SettingsPage> opened = [];
    await pumpHome(
        tester,
        Scaffold(
            body: SingleChildScrollView(
                child: SettingsList(
                    key: UniqueKey(),
                    facts: facts,
                    bank: bank,
                    onOpen: opened.add))),
        scale: scale,
        size: size);
    return opened;
  }

  testWidgets('settings: four that matter with their values, the rest folded',
      (tester) async {
    final opened = await pumpList(
        tester, const SetupFacts(payday: payday, bills: 3, foodLimit: 2500));
    expect(find.byType(KerbPlanRow), findsNWidgets(4));
    for (final String text in [
      paydayText(payday),
      '£25 a week',
      '3 added',
      'Connected'
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.text('Emergency fund'), findsNothing);
    await tester.tap(find.text('More'));
    await tester.pump();
    // Everything stays reachable.
    for (final SettingsPage page in SettingsPage.values) {
      await tester.ensureVisible(find.byKey(ValueKey(page)));
      await tester.tap(find.byKey(ValueKey(page)));
    }
    expect(opened.toSet(), SettingsPage.values.toSet());
    await tester.tap(find.text('Less'));
    await tester.pump();
    expect(find.byType(KerbPlanRow), findsNWidgets(4));
  });

  test('payday in words', () {
    String day(int d) =>
        paydayText(PaydaySettings(expectedIncome: 1, dayOfMonth: d));
    expect([for (final d in [1, 2, 3, 11, 12, 13, 21, 22, 23, 28]) day(d)], [
      'The 1st', 'The 2nd', 'The 3rd', 'The 11th', 'The 12th', 'The 13th', //
      'The 21st', 'The 22nd', 'The 23rd', 'The 28th'
    ]);
    expect(paydayText(null), 'Not set');
    expect(paydayText(const PaydaySettings()), 'Not set');
    expect(
        paydayText(const PaydaySettings(
            expectedIncome: 1, rule: PaydayRule.lastWorkingDay)),
        'Last working day');
  });

  testWidgets('nothing overflows, however small the phone or big the text',
      (tester) async {
    for (final double scale in [1, 1.34, 1.35, 3.1]) {
      for (final MonzoPhase bank in MonzoPhase.values) {
        await pumpList(
            tester,
            const SetupFacts(
                payday: PaydaySettings(
                    expectedIncome: 1, rule: PaydayRule.lastWorkingDay),
                foodLimit: 99999999,
                goal: 99999999,
                fund: 99999999,
                bills: 100,
                caps: 100,
                applePay: true),
            bank: bank,
            scale: scale,
            size: const Size(320, 568));
        await tester.ensureVisible(find.text('More'));
        await tester.tap(find.text('More'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    }
  });

  test('defaults match the food limit used everywhere', () {
    expect(const SetupFacts().foodLimit, const Targets().food);
  });
}
