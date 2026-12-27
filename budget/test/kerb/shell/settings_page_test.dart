// The settings page he sees first is short, says what each row does, and
// leaves nothing unreachable.

import 'package:budget/pages/settingsPage.dart';
import 'package:budget/widgets/exportDB.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/initializeBiometrics.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shell_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (whyNoSqlite() case final String why) {
    test('settings', () {}, skip: why);
    return;
  }

  Future<void> open(WidgetTester tester, Widget page) async {
    phoneSize(tester);
    await tester.runAsync(startShell);
    await tester.pumpWidget(
        shellApp(page is MorePages ? SingleChildScrollView(child: page) : page));
    await settle(tester);
  }

  testWidgets('seven rows at most, each with a line saying what it is',
      (tester) async {
    authAvailable = true;
    addTearDown(() => authAvailable = false);
    await open(tester, const MorePages());
    final rows = tester
        .widgetList<SettingsContainer>(find.byType(SettingsContainer))
        .toList();
    expect(rows.map((r) => r.title), [
      'Your money',
      'Appearance',
      'Notifications',
      'App lock',
      'Backup',
      'More settings',
      'About Kerb',
    ]);
    for (final row in rows) {
      expect(row.description, isNotEmpty, reason: row.title);
    }
    await finish(tester);
  });

  testWidgets('rows show the current value', (tester) async {
    await open(tester, const MorePages());
    expect(find.text('Same as your iPhone'), findsOneWidget);
    expect(find.text('Daily reminder on'), findsOneWidget);
    appStateSettings["theme"] = "dark";
    appStateSettings["notifications"] = false;
    await sharedPreferences.setString(
        lastBackupSavedKey, DateTime.now().toIso8601String());
    await tester.pumpWidget(shellApp(const SizedBox()));
    await tester
        .pumpWidget(shellApp(const SingleChildScrollView(child: MorePages())));
    await settle(tester);
    expect(find.text('Dark'), findsOneWidget);
    expect(find.text('Daily reminder off'), findsOneWidget);
    expect(find.text('Last saved today'), findsOneWidget);
    await finish(tester);
  });

  for (final (String name, Widget page) in [
    ('Appearance', const AppearancePage()),
    ('Backup', const BackupPage()),
    ('More settings', const SettingsPageFramework()),
    ('Adding payments', const AddingPaymentsPage()),
    ('Text, numbers and lists', const MoreOptionsPagePreferences()),
  ]) {
    testWidgets('$name opens and changes no saved setting', (tester) async {
      await open(tester, page);
      final Map<String, dynamic> before = {...appStateSettings};
      expect(tester.takeException(), isNull);
      expect(find.byType(SettingsContainer), findsWidgets);
      expect(find.textContaining('Cashew'), findsNothing);
      // Down to the last row.
      for (int i = 0; i < 6; i++) {
        await tester.drag(
            find.byType(Scrollable).first, const Offset(0, -500),
            warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      }
      expect(appStateSettings, before);
      await finish(tester);
    });
  }

  test('the title question is dropped once, and stays on if he wants it', () {
    final Map<String, dynamic> s = {"askForTransactionTitle": true};
    stopAskingForTitleOnce(s);
    expect(s["askForTransactionTitle"], false);
    s["askForTransactionTitle"] = true;
    stopAskingForTitleOnce(s);
    expect(s["askForTransactionTitle"], true);
    final Map<String, dynamic> notes = {
      "askForTransactionTitle": true,
      "askForTransactionNoteWithTitle": true
    };
    stopAskingForTitleOnce(notes);
    expect(notes["askForTransactionTitle"], true);
  });
}
