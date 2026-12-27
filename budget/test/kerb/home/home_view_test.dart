import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/home/ask_card_view.dart';
import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/home_summary_math.dart';
import 'package:budget/kerb/home/home_view.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/home/recent_view.dart';
import 'package:budget/kerb/home/setup_view.dart';
import 'package:budget/kerb/home/wants_card_view.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_harness.dart';

final Finder figure = find.byKey(const ValueKey('kerbWantsFigure'));
int figurePence(WidgetTester t) => t.widget<KerbAmount>(figure).pence;

/// Amounts anywhere but in the settings list, which shows his own limits.
final Finder money = find.byElementPredicate((e) {
  final Widget w = e.widget;
  return w is Text &&
      (w.data ?? w.textSpan!.toPlainText()).contains('£') &&
      e.findAncestorWidgetOfExactType<SettingsList>() == null;
});
double top(WidgetTester t, Finder f) => t.getTopLeft(f).dy;

/// The amounts listed in the wants card, below the figure.
int rowsTotal(WidgetTester t) {
  final Finder card = find.byType(WantsCard);
  int total = 0;
  for (final KerbRow r in t.widgetList<KerbRow>(
      find.descendant(of: card, matching: find.byType(KerbRow)))) {
    total += r.pence;
  }
  for (final KerbMoreRow r in t.widgetList<KerbMoreRow>(
      find.descendant(of: card, matching: find.byType(KerbMoreRow)))) {
    total += r.pence ?? 0;
  }
  return total;
}

void main() {
  setUpAll(loadFonts);

  group('normal', () {
    testWidgets('the figure, four wants and safe to spend show with no scroll',
        (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()));
      expect(find.text('Spent on wants'), findsOneWidget);
      expect(find.text('Since 28 Nov'), findsOneWidget);
      expect(find.text('Updated 09:14'), findsOneWidget);
      expect(find.text('£186.40'), findsOneWidget);
      expect(
          find.text('£32 more than at this point last period'), findsOneWidget);
      expect(find.text('7 payments'), findsOneWidget);
      expect(find.text('4 more wants'), findsOneWidget);
      expect(find.text('£24.10'), findsOneWidget);
      expect(find.text('8 days until payday (Wed 24 Dec)'), findsOneWidget);
      // The tab bar starts at 752 on this phone.
      final Finder safe = find.byKey(const ValueKey('kerbSafeToSpend'));
      expect(tester.getBottomLeft(safe).dy, lessThan(665));
      expect(top(tester, figure), greaterThan(103));
    });

    testWidgets('the rows add up to the figure', (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()));
      expect(figurePence(tester), 18640);
      expect(rowsTotal(tester), 18640);
      // And with a refund, a sixth want and only three rows.
      await pumpHome(
          tester,
          FakeHome(
              key: UniqueKey(),
              monzo: status(MonzoPhase.connected, last: DateTime(2025, 12, 13)),
              entries: [...usual(), want(9, 'Corner Kitchen', -1234)]));
      expect(figurePence(tester), 18640 - 1234);
      expect(rowsTotal(tester), figurePence(tester));
    });

    testWidgets('four wants or fewer: no amount on the last row',
        (tester) async {
      final List<String> opened = [];
      await pumpHome(
          tester,
          FakeHome(opened: opened.add, entries: [
            want(1, 'Threadbare', 4800),
            want(2, 'Daily Grind', 275),
          ]));
      expect(find.text('See all in Review'), findsOneWidget);
      expect(find.textContaining('more want'), findsNothing);
      expect(rowsTotal(tester), figurePence(tester));
      await tester.tap(find.text('See all in Review'));
      expect(opened, ['review']);
    });

    testWidgets('"4 more wants" lists them on the spot', (tester) async {
      final List<String> opened = [];
      await pumpHome(tester, FakeHome(entries: usual(), opened: opened.add));
      await tester.tap(find.text('4 more wants'));
      await tester.pump();
      expect(opened, isEmpty);
      expect(find.text('Little Fern'), findsOneWidget);
      expect(rowsTotal(tester), figurePence(tester));
      await tester.tap(find.text('See all in Review'));
      expect(opened, ['review']);
    });

    testWidgets('one tap opens a merchant or a payment', (tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final List<String> opened = [];
      await pumpHome(tester, FakeHome(entries: usual(), opened: opened.add));
      await tester.tap(find.text('Threadbare'));
      final Finder recent = find.text('Harbour Stores');
      await tester.ensureVisible(recent);
      await tester.tap(recent);
      expect(opened, ['shop Threadbare', 'pay Harbour Stores']);
      expect(
          tester.getSemantics(
              find.bySemanticsLabel('Threadbare, 1 payment, £48.00')),
          matchesSemantics(
              label: 'Threadbare, 1 payment, £48.00',
              isButton: true,
              hasTapAction: true));
      handle.dispose();
    });

    testWidgets('waste counts as a want, with no label', (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()));
      final FakeHomeState home = tester.state(find.byType(FakeHome));
      // ignore: invalid_use_of_protected_member
      home.setState(() => home.choices['harbour'] = 'waste');
      await tester.pump();
      expect(figurePence(tester), 18640 + 5190);
      expect(find.textContaining(RegExp('waste', caseSensitive: false)),
          findsNothing);
    });

    test('comparison wording', () {
      List<Entry> since(int last) => [
            want(1, 'Threadbare', 5000),
            Entry(DateTime(2025, 11, 1), 'Threadbare', 'Eating out', -last,
                categoryId: '1'),
          ];
      expect(comparisonText(glanceOf(since(3000))),
          '£20 more than at this point last period');
      expect(comparisonText(glanceOf(since(8000))),
          '£30 less than at this point last period');
      expect(comparisonText(glanceOf(since(5099))),
          'About the same as at this point last period');
      expect(comparisonText(glanceOf([want(1, 'Threadbare', 5000)])), isNull);
    });

    test('split bar parts fill the width and never vanish', () {
      final List<double> w = splitWidths([1, 1000000, 300], 330);
      expect(w.first, 4);
      expect(w.every((x) => x >= 4), isTrue);
      expect(w.reduce((a, b) => a + b) + 6, closeTo(330, 0.001));
      expect(splitWidths([5], 330), [330]);
    });

    testWidgets('screen reader hears one item per merchant and one for the bar',
        (tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await pumpHome(tester, FakeHome(entries: usual()));
      expect(find.bySemanticsLabel('Corner Kitchen, 7 payments, £62.30'),
          findsOneWidget);
      expect(find.bySemanticsLabel('Wants £186, needs £413, not sorted £73'),
          findsOneWidget);
      handle.dispose();
    });

    testWidgets('things to press are at least 44 tall', (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()));
      for (final InkWell w
          in tester.widgetList<InkWell>(find.byType(InkWell))) {
        if (w.onTap == null) continue;
        final Size size = tester.getSize(find.byWidget(w));
        expect(size.height, greaterThanOrEqualTo(44));
        expect(size.width, greaterThanOrEqualTo(44));
      }
    });
  });

  group('states', () {
    testWidgets('loading: grey shapes and no number', (tester) async {
      await pumpHome(
          tester,
          FakeHome(
              entries: const [],
              loaded: false,
              monzo: status(MonzoPhase.notSetUp)));
      expect(find.byType(WaitingCard), findsOneWidget);
      expect(money, findsNothing);
      expect(find.text('Safe to spend today'), findsNothing);
      expect(find.byType(SettingsList), findsOneWidget);
    });

    for (final (MonzoPhase phase, String button) in [
      (MonzoPhase.notSetUp, 'Connect your bank'),
      (MonzoPhase.readyToConnect, 'Connect your bank'),
      (MonzoPhase.waitingForLogin, 'Finish connecting'),
      (MonzoPhase.waitingForApproval, 'Finish connecting'),
    ]) {
      testWidgets('not connected: ${phase.name}', (tester) async {
        final List<String> opened = [];
        await pumpHome(
            tester,
            FakeHome(
                entries: const [], monzo: status(phase), opened: opened.add));
        expect(find.text('See what goes on wants'), findsOneWidget);
        await tester.tap(find.text(button));
        await tester.tap(find.text('Import a statement instead'));
        expect(opened, ['connect', 'review']);
        for (final String hidden in [
          'Safe to spend today',
          'Recent',
          'Plans',
          'Bills before payday'
        ]) {
          expect(find.text(hidden), findsNothing);
        }
        expect(money, findsNothing);
        expect(find.textContaining('Updated'), findsNothing);
      });
    }

    testWidgets('the bank can be skipped before there are any payments',
        (tester) async {
      final List<String> opened = [];
      await pumpHome(
          tester,
          FakeHome(
              entries: const [],
              monzo: status(MonzoPhase.notSetUp),
              opened: opened.add));
      await tester.tap(find.text('I’ll add payments myself'));
      expect(opened, ['skip bank']);
      HomeStage stage(bool skipped) => homeStage(
          data: glanceOf([]),
          status: status(MonzoPhase.notSetUp),
          hasEntries: false,
          skippedBank: skipped);
      expect(stage(false), HomeStage.connect);
      expect(stage(true), HomeStage.ready);
    });

    testWidgets('one next step, and no question while it is there',
        (tester) async {
      final List<String> opened = [];
      await pumpHome(
          tester,
          FakeHome(
              entries: usual(),
              step: SetupStep.bills,
              opened: opened.add));
      expect(find.byType(NextStepCard), findsOneWidget);
      expect(find.byType(AskCard), findsNothing);
      await tester.tap(find.text('Add bills'));
      await tester.tap(find.text('Skip'));
      expect(opened, ['step', 'skip']);
    });

    testWidgets('reconnecting but never finishing still says so',
        (tester) async {
      // Regression: tapping Reconnect and not approving in Monzo hid the
      // warning for good, so old figures looked current.
      for (final MonzoPhase phase in [
        MonzoPhase.waitingForLogin,
        MonzoPhase.waitingForApproval
      ]) {
        final List<String> opened = [];
        await pumpHome(
            tester,
            FakeHome(
                key: UniqueKey(),
                entries: usual(),
                opened: opened.add,
                monzo: status(phase, last: DateTime(2025, 12, 13, 18, 40))));
        expect(find.text('Newer payments are missing.'), findsOneWidget);
        await tester.tap(find.text('Finish'));
        expect(opened, ['connect']);
      }
    });

    testWidgets('typing payments in and never connecting is normal',
        (tester) async {
      await pumpHome(tester,
          FakeHome(entries: usual(), monzo: status(MonzoPhase.notSetUp)));
      expect(find.text('£186.40'), findsOneWidget);
      expect(find.byType(StaleStrip), findsNothing);
      expect(find.byType(ConnectCard), findsNothing);
      expect(find.textContaining('Updated'), findsNothing);
    });

    testWidgets('importing for the first time', (tester) async {
      await pumpHome(tester,
          FakeHome(entries: usual(), monzo: status(MonzoPhase.syncing)));
      expect(find.text('Bringing in your payments'), findsOneWidget);
      expect(find.text('This can take a few minutes the first time.'),
          findsOneWidget);
      expect(find.text('Updating'), findsOneWidget);
      expect(money, findsNothing);
    });

    testWidgets('stale: strip, three wants, and the right button',
        (tester) async {
      for (final (MonzoPhase phase, String button, String page) in [
        (MonzoPhase.needsReconnect, 'Reconnect', 'connect'),
        (MonzoPhase.connected, 'Update now', 'update'),
      ]) {
        final List<String> opened = [];
        await pumpHome(
            tester,
            FakeHome(
                key: UniqueKey(),
                entries: usual(),
                opened: opened.add,
                monzo: status(phase, last: DateTime(2025, 12, 13, 18, 40))));
        expect(find.text('Last updated Sat 13 Dec, 18:40'), findsOneWidget);
        expect(find.text('Newer payments are missing.'), findsOneWidget);
        expect(find.text('5 more wants'), findsOneWidget);
        expect(rowsTotal(tester), figurePence(tester));
        expect(find.text('Updated Sat 13 Dec'), findsNothing);
        await tester.tap(find.text(button));
        expect(opened, [page]);
        // The + button covers y 665 to 725.
        final Finder safe = find.byKey(const ValueKey('kerbSafeToSpend'));
        expect(tester.getBottomLeft(safe).dy, lessThan(665));
      }
    });

    test('what counts as stale, and the note in the app bar', () {
      MonzoStatus at(DateTime? last, [MonzoPhase p = MonzoPhase.connected]) =>
          status(p, last: last);
      final DateTime lateYesterday = DateTime(2025, 12, 15, 22);
      expect(homeIsStale(at(lateYesterday), now), isFalse);
      expect(homeUpdatedText(at(lateYesterday), now), 'Updated Mon 15 Dec');
      expect(homeIsStale(at(DateTime(2025, 12, 15, 9)), now), isTrue);
      expect(homeIsStale(at(null), now), isTrue);
      expect(homeIsStale(at(DateTime(2025, 12, 1), MonzoPhase.syncing), now),
          isFalse);
      expect(homeUpdatedText(at(null, MonzoPhase.notSetUp), now), isNull);
      expect(homeUpdatedText(at(now, MonzoPhase.syncing), now), 'Updating');
    });

    testWidgets('no spending yet', (tester) async {
      await pumpHome(tester, const FakeHome(entries: []));
      expect(find.text('£0.00'), findsOneWidget);
      expect(find.text('No spending yet this period'), findsOneWidget);
      expect(find.byType(KerbRow), findsNothing);
      expect(find.textContaining('Needs'), findsNothing);
      expect(find.text('Recent'), findsNothing);
    });

    testWidgets('everything unsorted never shows £0.00', (tester) async {
      final List<Entry> entries = [
        unsorted(14, 'Harbour Stores', 3190),
        unsorted(10, 'Odds and Ends', 41220),
        unsorted(2, 'Harbour Stores', 2000),
      ];
      await pumpHome(tester, FakeHome(entries: entries));
      expect(find.text('Not sorted yet'), findsOneWidget);
      expect(find.text('£464.10'), findsOneWidget);
      expect(find.textContaining('£0.00'), findsNothing);
      expect(
          find.text('Kerb can’t tell your wants from your needs yet. '
              'Start with the one below.'),
          findsOneWidget);
      // The question comes straight after, before safe to spend.
      expect(top(tester, find.byType(AskCard)),
          lessThan(top(tester, find.text('Safe to spend today'))));

      // A need still leaves no wants. No question is left to point at.
      await tester.tap(find.text('Need'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      expect(find.textContaining('£0.00'), findsNothing);
      expect(find.text('Not sorted yet'), findsOneWidget);
      expect(find.textContaining('below'), findsNothing);
      expect(find.byType(AskCard), findsNothing);
      expect(find.text('Sort them yourself'), findsOneWidget);
    });

    testWidgets('only needs', (tester) async {
      await pumpHome(
          tester, FakeHome(entries: [need(2, 'Green Basket', 38570)]));
      expect(find.text('£0.00'), findsOneWidget);
      expect(find.text('Everything so far is a need'), findsOneWidget);
      expect(find.text('£386'), findsOneWidget);
      expect(find.byType(AskCard), findsNothing);
    });

    testWidgets('payday not set', (tester) async {
      final List<String> opened = [];
      await pumpHome(
          tester,
          FakeHome(
              entries: usual(),
              opened: opened.add,
              summary: const HomeSummaryData(
                  budget: null, overCaps: [], warningCaps: [])));
      expect(find.text('£186.40'), findsOneWidget);
      expect(find.text('See what’s safe to spend each day'), findsOneWidget);
      await tester.tap(find.text('Set up your payday budget'));
      expect(opened, ['payday']);
    });

    testWidgets('overspent turns only the safe to spend card rose',
        (tester) async {
      await pumpHome(
          tester, FakeHome(entries: usual(), summary: budget(spent: 1084.20)));
      expect(
          find.text('Over budget by £84.20 this pay period'), findsOneWidget);
      Color? card(Finder of) => tester
          .widget<Material>(
              find.ancestor(of: of, matching: find.byType(Material)).first)
          .color;
      expect(
          card(find.text('Safe to spend today')), KerbColors.light.alertTint);
      expect(card(find.text('Spent on wants')), KerbColors.light.card);
    });

    testWidgets('cap warnings sit under safe to spend', (tester) async {
      NamedCapStatus cap(String name, double spent) => NamedCapStatus(
          CapStatus(
              cap: const CategoryCap(
                  categoryPk: '1', limit: 50, period: CapPeriod.monthly),
              range: period,
              spent: spent),
          name);
      final List<String> opened = [];
      await pumpHome(
          tester,
          FakeHome(
              entries: usual(),
              opened: opened.add,
              summary: HomeSummaryData(
                  budget: budget().budget,
                  overCaps: [cap('Clothes', 60)],
                  warningCaps: [cap('Coffee', 45)])));
      expect(find.text('Over by £10.00'), findsOneWidget);
      expect(find.text('90% · £5.00 left'), findsOneWidget);
      await tester.tap(find.text('Clothes'));
      expect(opened, ['caps']);
    });

    testWidgets('payments to check: one row under safe to spend, none at zero',
        (tester) async {
      final ValueNotifier<int> toCheck = ValueNotifier(0);
      addTearDown(toCheck.dispose);
      final List<String> opened = [];
      await pumpHome(tester,
          FakeHome(entries: usual(), toCheck: toCheck, opened: opened.add));
      expect(find.textContaining('to check'), findsNothing);
      final double question = top(tester, find.byType(AskCard));

      toCheck.value = 2;
      await tester.pump();
      final Finder row = find.text('2 payments to check');
      expect(top(tester, row),
          greaterThan(top(tester, find.text('Safe to spend today'))));
      expect(top(tester, row), lessThan(top(tester, find.byType(AskCard))));
      await tester.tap(row);
      expect(opened, ['check']);

      toCheck.value = 1;
      await tester.pump();
      expect(find.text('1 payment to check'), findsOneWidget);
      toCheck.value = 0;
      await tester.pump();
      expect(find.textContaining('to check'), findsNothing);
      // No gap is left behind either.
      expect(top(tester, find.byType(AskCard)), question);
    });

    testWidgets('a bills shortfall moves the bills up', (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()));
      expect(top(tester, find.text('Bills before payday')),
          greaterThan(top(tester, find.text('Plans'))));
      await pumpHome(tester,
          FakeHome(key: UniqueKey(), entries: usual(), billsShort: true));
      expect(top(tester, find.text('Bills before payday')),
          lessThan(top(tester, find.byType(AskCard))));
      expect(top(tester, find.text('Bills before payday')),
          greaterThan(top(tester, find.text('Safe to spend today'))));
    });
  });

  group('the question', () {
    testWidgets('one per app open, and it closes after five seconds',
        (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()));
      final FakeHomeState home = tester.state(find.byType(FakeHome));
      expect(find.text('Is Harbour Stores a need or a want?'), findsOneWidget);
      expect(
          find.text('£51.90 over 2 payments, not sorted yet'), findsOneWidget);
      await tester.ensureVisible(find.text('Want'));
      await tester.tap(find.text('Want'));
      await tester.pump();
      expect(home.choices, {'harbour': 'want'});
      expect(find.text('Harbour Stores saved as a want'), findsOneWidget);
      expect(figurePence(tester), 18640 + 5190);
      // The figures now suggest another merchant; it is never asked about.
      expect(find.textContaining('Is Odds and Ends'), findsNothing);
      await tester.pump(const Duration(milliseconds: 4900));
      expect(find.text('Undo'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(AskCard), findsNothing);
      await tester.pump(const Duration(minutes: 5));
      expect(find.byType(AskCard), findsNothing);
    });

    testWidgets('skip never asks about that merchant again', (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()));
      final FakeHomeState home = tester.state(find.byType(FakeHome));
      await tester.ensureVisible(find.text('Skip'));
      await tester.tap(find.text('Skip'));
      await tester.pump();
      expect(find.byType(AskCard), findsNothing);
      expect(home.choices, isEmpty);
      // Next time the app is opened, the next one.
      home.ask.reopened();
      await tester.pump();
      expect(find.text('Is Odds and Ends a need or a want?'), findsOneWidget);
    });

    testWidgets('coming back to the app allows one more question',
        (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()));
      final FakeHomeState home = tester.state(find.byType(FakeHome));
      await tester.ensureVisible(find.text('Want'));
      await tester.tap(find.text('Want'));
      await tester.pump();
      // Not while the last answer can still be undone.
      home.ask.reopened();
      await tester.pump();
      expect(find.text('Harbour Stores saved as a want'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(find.byType(AskCard), findsNothing);
      home.ask.reopened();
      await tester.pump();
      expect(find.text('Is Odds and Ends a need or a want?'), findsOneWidget);
    });

    testWidgets('undo takes the answer back', (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()));
      final FakeHomeState home = tester.state(find.byType(FakeHome));
      await tester.ensureVisible(find.text('Need'));
      await tester.tap(find.text('Need'));
      await tester.pump();
      expect(find.text('Harbour Stores saved as a need'), findsOneWidget);
      await tester.ensureVisible(find.text('Undo'));
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(home.choices, isEmpty);
      expect(figurePence(tester), 18640);
      // Asked again, as it wasn't answered; and only once.
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('Is Harbour Stores a need or a want?'), findsOneWidget);
      await tester.tap(find.text('Want'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      expect(find.byType(AskCard), findsNothing);
    });

    testWidgets('answering while nothing is sorted keeps Undo in place',
        (tester) async {
      await pumpHome(
          tester,
          FakeHome(entries: [
            unsorted(14, 'Harbour Stores', 3190),
            unsorted(10, 'Odds and Ends', 2200),
          ]));
      await tester.tap(find.text('Want'));
      await tester.pump();
      expect(find.text('Spent on wants'), findsOneWidget);
      expect(top(tester, find.text('Undo')),
          lessThan(top(tester, find.text('Safe to spend today'))));
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a failed save says so and can be tried again', (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()));
      final FakeHomeState home = tester.state(find.byType(FakeHome));
      home.failNext = true;
      await tester.ensureVisible(find.text('Want'));
      await tester.tap(find.text('Want'));
      await tester.pump();
      expect(find.text('That didn’t save. Try again.'), findsOneWidget);
      await tester.tap(find.text('Want'));
      await tester.pump();
      expect(find.text('Harbour Stores saved as a want'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });
  });

  group('recent', () {
    testWidgets('day headings, kinds and money in', (tester) async {
      final List<String> opened = [];
      await pumpHome(tester, FakeHome(entries: usual(), opened: opened.add));
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Sun 14 Dec'), findsOneWidget);
      expect(find.text('£43.15'), findsOneWidget);
      expect(find.text('Groceries · Likely need'), findsOneWidget);
      expect(find.text('General · Not sorted'), findsOneWidget);
      expect(find.text('Money in'), findsOneWidget);
      expect(find.text('+£12.00'), findsOneWidget);
      await tester.ensureVisible(find.text('See all'));
      await tester.tap(find.text('See all'));
      expect(opened, ['payments']);
    });

    test('whole days until there are five', () {
      final List<RecentDay> days = recentDays([
        for (int i = 0; i < 3; i++) want(16, 'Shop $i', 100),
        for (int i = 0; i < 4; i++) want(15, 'Shop $i', 100),
        want(14, 'Shop', 100),
      ]);
      expect([for (final RecentDay d in days) d.entries.length], [3, 4]);
      expect(days.last.spent, 400);
    });

    test('a very busy day shows ten and no total', () {
      final List<RecentDay> days =
          recentDays([for (int i = 0; i < 14; i++) want(16, 'Shop $i', 100)]);
      expect(days.single.entries, hasLength(10));
      expect(days.single.spent, isNull);
    });
  });

  group('no overflow', () {
    const String long =
        'The Extraordinarily Long Named Restaurant and Bar Company of Somewhere';
    List<Entry> huge() => [
          want(16, long, 6230000),
          want(
              15, 'Threadbareandverylongwithoutspacesatallinitanywhere', 48000),
          for (int i = 0; i < 6; i++) want(3, 'Shop $i', 2060342),
          want(3, 'Last Shop', 3),
          need(4, 'Green Basket', 41285012),
          unsorted(14, long.toUpperCase(), 3890077),
          Entry(DateTime(2025, 12, 14), long, 'Transfers', 99999999),
          pay(DateTime(2025, 11, 1), long, 100, 'Eating out', '1'),
        ];

    for (final bool stale in [false, true]) {
      for (final double scale in [1, 1.34, 1.35, 2, 3.1]) {
        testWidgets('at $scale, stale $stale', (tester) async {
          for (final (List<Entry> entries, HomeSummaryData summary) in [
            (usual(), budget()),
            (huge(), budget(income: 1000000, spent: 12345.67)),
            (huge(), budget(income: 1, spent: 123456.78)),
            ([unsorted(2, long, 18640055)], budget()),
            (<Entry>[], budget()),
          ]) {
            await pumpHome(
                tester,
                FakeHome(
                    key: UniqueKey(),
                    entries: entries,
                    summary: summary,
                    toCheck: ValueNotifier(12345),
                    monzo: stale
                        ? status(MonzoPhase.needsReconnect,
                            last: DateTime(2025, 12, 13, 18, 40))
                        : null),
                scale: scale);
            expect(tester.takeException(), isNull);
            if (entries.isNotEmpty && figurePence(tester) != 18640055) {
              expect(rowsTotal(tester), figurePence(tester));
            }
            // The figure stays inside its card.
            expect(tester.getRect(figure).right, lessThanOrEqualTo(360.01));
          }
          for (final MonzoPhase p in [
            MonzoPhase.notSetUp,
            MonzoPhase.syncing
          ]) {
            await pumpHome(tester,
                FakeHome(key: UniqueKey(), entries: const [], monzo: status(p)),
                scale: scale);
            expect(tester.takeException(), isNull);
          }
        });
      }
    }

    testWidgets('a six-figure amount reads in full', (tester) async {
      await pumpHome(
          tester,
          FakeHome(entries: [
            want(2, 'Threadbare', 18640055),
          ]));
      expect(find.text('£186,400.55'),
          findsNWidgets(4)); // figure, row, day, payment
      expect(find.text('£186,401'), findsOneWidget);
    });

    testWidgets(
        'large text: merchants come before the split, top want on '
        'screen', (tester) async {
      await pumpHome(tester, FakeHome(entries: usual()), scale: 3.1);
      final Finder first = find.byType(KerbRow).first;
      expect(tester.getBottomLeft(figure).dy, lessThan(752));
      expect(tester.getBottomLeft(first).dy, lessThan(752));
      expect(top(tester, find.text('£32 more than at this point last period')),
          greaterThan(top(tester, first)));
      // Capped at 1.4 times.
      expect(tester.getSize(figure).height, closeTo(51 * 1.4, 1));
    });

    testWidgets('a narrow phone', (tester) async {
      for (final double scale in [1, 1.3, 1.34, 1.35, 2, 3.1]) {
        for (final SetupStep? step in [null, ...SetupStep.values]) {
          await pumpHome(
              tester,
              FakeHome(
                  key: UniqueKey(),
                  entries: huge(),
                  step: step,
                  toCheck: ValueNotifier(12345),
                  monzo: status(MonzoPhase.needsReconnect,
                      last: DateTime(2025, 12, 13, 18, 40)),
                  summary: budget(income: 1, spent: 123456.78)),
              scale: scale,
              size: const Size(320, 568));
          expect(tester.takeException(), isNull,
              reason: 'scale $scale, step $step');
        }
        await pumpHome(
            tester,
            FakeHome(
                key: UniqueKey(),
                entries: const [],
                monzo: status(MonzoPhase.notSetUp)),
            scale: scale,
            size: const Size(320, 568));
        expect(tester.takeException(), isNull);
      }
    });
  });

  test('colours match the brief in both themes', () {
    expect(KerbColors.light.want, const Color(0xFFB98040));
    expect(KerbColors.dark.page, const Color(0xFF071D1C));
  });
}
