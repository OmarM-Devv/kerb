// Made-up data and a phone-sized page for the home screen tests.

import 'dart:convert';

import 'package:budget/kerb/bills/bills_card.dart';
import 'package:budget/kerb/emergency/emergency_page.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/food/food_card.dart';
import 'package:budget/kerb/glance/glance_math.dart';
import 'package:budget/kerb/glance/glance_model.dart';
import 'package:budget/kerb/home/ask_card_view.dart';
import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/home_summary_math.dart';
import 'package:budget/kerb/home/home_view.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/home/kerb_home_summary_view.dart';
import 'package:budget/kerb/home/setup_view.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tue 16 Dec 2025. The pay period began on 28 Nov; payday is Wed 24 Dec.
final DateTime now = DateTime(2025, 12, 16, 9, 41);
final DateRange period =
    DateRange(DateTime(2025, 11, 28), DateTime(2025, 12, 24));
final DateRange previous =
    DateRange(DateTime(2025, 10, 24), DateTime(2025, 11, 28));
final FoodRules rules = FoodRules({});

/// The app's real fonts and icons, so text has its true width.
Future<void> loadFonts() async {
  final List<dynamic> manifest =
      json.decode(await rootBundle.loadString('FontManifest.json'))
          as List<dynamic>;
  for (final dynamic family in manifest) {
    final FontLoader loader = FontLoader(family['family'] as String);
    for (final dynamic font in family['fonts'] as List<dynamic>) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

Entry pay(DateTime day, String name, int pence, String category, String id) =>
    Entry(DateTime(day.year, day.month, day.day, 8), name, category, -pence,
        categoryId: id);

Entry want(int day, String name, int pence) =>
    pay(DateTime(2025, 12, day), name, pence, 'Eating out', '1');
Entry need(int day, String name, int pence) =>
    pay(DateTime(2025, 12, day), name, pence, 'Groceries', '2');

/// From £20: Kerb takes anything smaller for a want.
Entry unsorted(int day, String name, int pence) =>
    pay(DateTime(2025, 12, day), name, pence, 'General', 'general-pk');

/// Wants £186.40, needs £412.85, not sorted £72.90.
List<Entry> usual() => [
      want(16, 'Daily Grind', 560),
      need(15, 'Green Basket', 2715),
      want(15, 'Corner Kitchen', 1600),
      unsorted(14, 'Harbour Stores', 2790),
      Entry(DateTime(2025, 12, 14, 7), 'A Friend', 'Transfers', 1200),
      for (int i = 0; i < 8; i++) want(i + 1, 'Daily Grind', 275),
      for (int i = 0; i < 5; i++) want(i + 2, 'Corner Kitchen', 772),
      want(8, 'Corner Kitchen', 770),
      want(4, 'Threadbare', 4800),
      want(5, 'Night Owl Cinema', 1100),
      want(6, 'Night Owl Cinema', 1150),
      want(3, 'Paper Moon', 900),
      want(3, 'Tin Whistle', 800),
      want(3, 'Blue Door', 500),
      want(3, 'Little Fern', 400),
      need(2, 'Green Basket', 38570),
      unsorted(2, 'Harbour Stores', 2400),
      unsorted(2, 'Odds and Ends', 2100),
      pay(DateTime(2025, 11, 1), 'Corner Kitchen', 15440, 'Eating out', '1'),
    ];

GlanceData glanceOf(List<Entry> entries,
        [Map<String, dynamic> choices = const {},
        Set<String> skipped = const {}]) =>
    computeGlance(
        entries: entries,
        choices: choices,
        rules: rules,
        period: period,
        previousPeriod: previous,
        skipped: skipped,
        now: now);

MonzoStatus status(MonzoPhase phase, {DateTime? last}) =>
    MonzoStatus(phase: phase, lastSyncAt: last);
final MonzoStatus synced =
    status(MonzoPhase.connected, last: DateTime(2025, 12, 16, 9, 14));

/// Safe to spend for [income] less [spent] so far; £24.10 a day by default.
HomeSummaryData budget({double income = 1000, double spent = 807.20}) =>
    HomeSummaryData(
        budget: computeSafeToSpend(
            PaydaySettings(expectedIncome: income),
            [
              KerbTxn(
                  id: 'a',
                  amount: -spent,
                  date: DateTime(2025, 12, 1),
                  categoryPk: '3')
            ],
            now),
        overCaps: const [],
        warningCaps: const []);

/// Feeds the home screen the way KerbHubPage does, from entries and answers.
class FakeHome extends StatefulWidget {
  const FakeHome(
      {super.key,
      required this.entries,
      this.loaded = true,
      this.summary,
      this.monzo,
      this.billsShort = false,
      this.toCheck,
      this.step,
      this.facts = const SetupFacts(
          payday: PaydaySettings(expectedIncome: 1000), bills: 2),
      this.opened});

  final List<Entry> entries;
  final bool loaded, billsShort;
  final HomeSummaryData? summary;
  final MonzoStatus? monzo;
  final ValueNotifier<int>? toCheck;
  final SetupStep? step;
  final SetupFacts facts;
  final void Function(String page)? opened;

  @override
  State<FakeHome> createState() => FakeHomeState();
}

class FakeHomeState extends State<FakeHome> {
  final Map<String, dynamic> choices = {};
  bool failNext = false;

  final Set<String> skipped = {};

  late final AskSession ask = AskSession(
      skip: (key) async => setState(() => skipped.add(key)),
      (key, choice) async {
    if (failNext) {
      failNext = false;
      throw StateError('fake');
    }
    setState(() {
      choice == null ? choices.remove(key) : choices[key] = choice.name;
    });
  });

  @override
  void dispose() {
    ask.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    final MonzoStatus monzo = widget.monzo ?? synced;
    final String? updated = homeUpdatedText(monzo, now);
    VoidCallback open(String page) => () => widget.opened?.call(page);
    return Scaffold(
      backgroundColor: c.page,
      body: SingleChildScrollView(
        child: Column(children: [
          const SizedBox(height: 47),
          SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(children: [
                const Expanded(
                    child: KerbText('Kerb', 25, 32,
                        bold: true, scaler: TextScaler.noScaling)),
                if (updated != null)
                  KerbText(updated, 13, 17,
                      color: c.ink2, scaler: TextScaler.noScaling),
              ]),
            ),
          ),
          KerbHomeView(
            data: widget.loaded ? glanceOf(widget.entries, choices, skipped) : null,
            status: monzo,
            entries: widget.entries,
            now: now,
            ask: ask,
            kindOf: (e) => kindOf(e, choices, rules),
            guessed: (e) => savedChoice(e, choices) == null,
            nextStep: widget.step == null
                ? null
                : NextStepCard(
                    step: widget.step!,
                    onOpen: open('step'),
                    onSkip: open('skip')),
            onEntry: (e) => open('pay ${e.name}')(),
            onMerchant: (m) => open('shop ${m.name}')(),
            onSort: open('sort'),
            onSkipBank: open('skip bank'),
            billsShort: widget.billsShort,
            safeToSpend: KerbHomeSummaryCard(
                data: widget.summary ?? budget(),
                offerSetup: widget.step == null,
                onOpenPayday: open('payday'),
                onOpenCaps: open('caps')),
            toCheck: widget.toCheck,
            plans: [
              FoodRow(
                  food: FoodWeek([want(16, 'Daily Grind', 3100)], rules, now,
                      DateTime(2025, 6), DateTime.monday, 4000),
                  first: true,
                  onTap: open('food')),
              KerbPlanRow(
                  title: 'Savings',
                  detail: '£250 planned this period',
                  onTap: open('savings')),
            ],
            fund: const KerbCardTheme(child: FundCard(fund: null)),
            bills: const KerbCardTheme(child: BillsCard(plan: null)),
            settings: [
              SettingsList(
                  facts: widget.facts,
                  bank: monzo.phase,
                  onOpen: (page) => open(page.name)())
            ],
            onReview: open('review'),
            onConnect: open('connect'),
            onUpdate: open('update'),
            onCheck: open('check'),
            onSeeAll: open('payments'),
          ),
          const SizedBox(height: 90),
        ]),
      ),
    );
  }
}

/// A 390x844 phone unless told otherwise. Any overflow fails the test.
Future<void> pumpHome(WidgetTester tester, Widget home,
    {bool dark = false,
    double scale = 1,
    Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    themeAnimationDuration: Duration.zero,
    theme: ThemeData(
        fontFamily: 'Avenir',
        brightness: dark ? Brightness.dark : Brightness.light),
    home: home,
  ));
  await tester.pump();
}
