// Draws the real widgets to PNG, to look at beside the design. Skipped
// unless KERB_SHOTS names a folder:
//   KERB_SHOTS=/some/folder flutter test test/kerb/home/home_shots_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/home_summary_math.dart';
import 'package:budget/kerb/home/setup_view.dart';
import 'package:budget/kerb/home/sort_sheet.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/setup/welcome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_harness.dart';

void _ignore(SettingsPage page) {}

void main() {
  final String? folder = Platform.environment['KERB_SHOTS'];
  setUpAll(loadFonts);

  final MonzoStatus stale =
      status(MonzoPhase.needsReconnect, last: DateTime(2025, 12, 13, 18, 40));
  final Map<String, FakeHome Function()> states = {
    'normal': () => FakeHome(entries: usual()),
    'not-connected': () =>
        FakeHome(entries: const [], monzo: status(MonzoPhase.notSetUp)),
    'everything-unsorted': () => FakeHome(entries: [
          for (final Entry e in usual())
            if (e.pence > 0)
              e
            else
              Entry(e.when, e.name, 'General', e.pence * 9, categoryId: 'x')
        ]),
    'overspent': () =>
        FakeHome(entries: usual(), summary: budget(spent: 1084.20)),
    'stale': () => FakeHome(entries: usual(), monzo: stale),
  };

  Future<void> shoot(WidgetTester tester, String name, Widget home,
      {bool dark = false,
      double scale = 1,
      Size size = const Size(390, 844)}) async {
    final GlobalKey key = GlobalKey();
    await pumpHome(tester, RepaintBoundary(key: key, child: home),
        dark: dark, scale: scale, size: size);
    await tester.runAsync(() async {
      final RenderRepaintBoundary box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final ui.Image image = await box.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$folder/$name.png')
          .writeAsBytes(data!.buffer.asUint8List(), flush: true);
    });
  }

  testWidgets('home screen pictures', (tester) async {
    for (final bool dark in [false, true]) {
      final String theme = dark ? 'dark' : 'light';
      for (final MapEntry<String, FakeHome Function()> s in states.entries) {
        await shoot(tester, '${s.key}-$theme', s.value(), dark: dark);
      }
      await shoot(tester, 'normal-full-$theme', FakeHome(entries: usual()),
          dark: dark, size: const Size(390, 1740));
      await shoot(
          tester,
          'next-step-$theme',
          FakeHome(
              entries: usual(),
              step: SetupStep.payday,
              summary: const HomeSummaryData(
                  budget: null, overCaps: [], warningCaps: [])),
          dark: dark);
      await shoot(
          tester,
          'sheet-$theme',
          const Scaffold(
              body: Align(
                  alignment: Alignment.bottomCenter,
                  child: SortSheet(
                      name: 'Corner Kitchen',
                      detail: '£16.00 on Mon 15 Dec',
                      kind: Choice.want,
                      guessed: true,
                      category: 'Eating out'))),
          dark: dark);
      await shoot(tester, 'first-run-$theme', const FirstRun(), dark: dark);
      await shoot(
          tester,
          'settings-$theme',
          const Scaffold(
              body: SingleChildScrollView(
                  child: KerbCard(
                      child: SettingsList(
                          open: true,
                          facts: SetupFacts(
                              payday: PaydaySettings(
                                  expectedIncome: 1,
                                  rule: PaydayRule.lastWorkingDay),
                              bills: 4),
                          bank: MonzoPhase.connected,
                          onOpen: _ignore)))),
          dark: dark);
    }
    await shoot(tester, 'small-light', FakeHome(entries: usual()),
        size: const Size(320, 1900));
    await shoot(tester, 'normal-x3.1-light', FakeHome(entries: usual()),
        scale: 3.1);
  }, skip: folder == null);
}
