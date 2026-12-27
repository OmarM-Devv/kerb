import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/shortcuts/apple_pay_logger.dart';
import 'package:budget/kerb/shortcuts/shortcuts_setup_body.dart';
import 'package:budget/kerb/shortcuts/shortcuts_steps.dart';
import 'package:budget/kerb/shortcuts/tap_log.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late int runs;
  late List<String> opened;
  late InMemoryKerbStore store;

  Future<void> pump(WidgetTester tester, {int? ios}) async {
    runs = 0;
    opened = [];
    store = InMemoryKerbStore();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ShortcutsSetupBody(
            iosMajor: ios,
            openShortcuts: (url) async {
              opened.add('$url');
              return opened.length == 1;
            },
            lastTap: () => TapLog.last(store),
            runTest: () async {
              runs++;
              return const ApplePayLogResult(ApplePayLogStatus.logged);
            },
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the steps and runs the test', (tester) async {
    await pump(tester);
    expect(find.textContaining('Log Apple Pay payment'), findsOneWidget);
    expect(find.text(applePayUrlTemplate), findsNothing);
    await tap(tester, 'linkInstead');
    expect(find.text(applePayUrlTemplate), findsOneWidget);

    await tap(tester, 'testApplePay');
    expect(runs, 1);
    expect(find.byKey(const ValueKey('testResult')), findsOneWidget);
    expect(find.textContaining('It works'), findsOneWidget);
  });

  testWidgets('shows the steps for his iOS, and opens Shortcuts there',
      (tester) async {
    await pump(tester, ios: 26);
    expect(find.text(oldSteps[1]), findsOneWidget);
    expect(find.text(newSteps[1]), findsNothing);
    await tap(tester, 'openShortcuts');
    expect(opened, ['shortcuts://']);

    await tap(tester, 'otherVersion');
    expect(find.text(newSteps[1]), findsOneWidget);
    await tap(tester, 'openShortcuts');
    expect(opened.last, 'shortcuts://create-shortcut');
    expect(find.textContaining("Couldn't open Shortcuts"), findsOneWidget);

    expect(iosMajorVersion('Version 27.1 (Build 24B83)'), 27);
    expect(iosMajorVersion('Version 18.0'), 18);
    expect(iosMajorVersion('odd'), isNull);
  });

  testWidgets('says when a payment last came in', (tester) async {
    await pump(tester);
    expect(find.textContaining('No Apple Pay payments logged yet'),
        findsOneWidget);
    await TapLog.add(store, 'a', (
      pence: -340,
      merchant: 'Fake Cafe',
      time: DateTime(2026, 12, 11, 9, 5)
    ));
    await TapLog.add(store, 'b',
        (pence: -100, merchant: 'Old', time: DateTime(2026, 12, 1)));
    await tester.pumpAndSettle();
    expect(
        find.text('Last payment logged: £3.40 at Fake Cafe, Fri 11 Dec 09:05.'),
        findsOneWidget);
  });
}
