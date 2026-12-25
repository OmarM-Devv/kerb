// Draws the real widgets to PNG, to look at beside the design. Skipped
// unless KERB_SHOTS names a folder:
//   KERB_SHOTS=/some/folder flutter test test/kerb/home/home_shots_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_harness.dart';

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
              Entry(e.when, e.name, 'Shopping', e.pence, categoryId: '3')
        ]),
    'overspent': () =>
        FakeHome(entries: usual(), summary: budget(spent: 1084.20)),
    'stale': () => FakeHome(entries: usual(), monzo: stale),
  };

  Future<void> shoot(WidgetTester tester, String name, FakeHome home,
      {bool dark = false, double scale = 1, double? height}) async {
    final GlobalKey key = GlobalKey();
    await pumpHome(tester, RepaintBoundary(key: key, child: home),
        dark: dark, scale: scale);
    if (height != null) {
      tester.view.physicalSize = Size(780, height * 2);
      await tester.pump();
    }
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
          dark: dark, height: 1520);
    }
    await shoot(tester, 'normal-x3.1-light', FakeHome(entries: usual()),
        scale: 3.1);
  }, skip: folder == null);
}
