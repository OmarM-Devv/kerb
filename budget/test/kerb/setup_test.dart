import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/kerb/setup/welcome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('empty setup defaults to £25 with no goal', () {
    final targets = Targets.fromJson(null);
    expect(targets.food, 2500);
    expect(targets.goal, isNull);
  });
  test('pence round trip, including a strict zero limit', () {
    final targets = Targets.fromJson(
        Targets(food: targetPence('0')!, goal: targetPence('£123.4')).toJson());
    expect(targets.food, 0);
    expect(targets.goal, 12340);
    expect(targetPence('2,05'), 205);
    for (final s in ['-10', '1.234', '', '1e6', 'NaN']) {
      expect(targetPence(s), isNull);
    }
  });

  group('screens', () {
    late InMemoryKerbStore store;
    setUp(() => KerbStore.instance = store = InMemoryKerbStore());
    tearDown(() => KerbStore.instance = SharedPrefsKerbStore());

    testWidgets('first run is one tap, and can be tried again if it fails',
        (tester) async {
      bool broken = true;
      int opened = 0;
      await tester.pumpWidget(MaterialApp(
          home: FirstRun(
              prepare: () async {
                if (broken) throw StateError('fake');
              },
              finish: () async => opened++)));
      final Finder button = find.text('Open Kerb');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(opened, 0);
      expect(find.text('Kerb couldn’t get ready. Try again.'), findsOneWidget);
      broken = false;
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(store.values.keys, ['started']);
    });

    Future<void> open(WidgetTester tester, {required bool goal}) async {
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) =>
                              KerbWelcome(edit: true, goalOnly: goal))),
                  child: const Text('open')))));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('the food limit and the goal each keep the other',
        (tester) async {
      final DateTime by = DateTime(2030, 6);
      await store.setJson(
          Targets.key,
          Targets(food: 4000, day: 3, goal: 90000, by: by, other: 500)
              .toJson());
      await open(tester, goal: false);
      await tester.enterText(find.byType(TextField).first, '');
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(find.text('Enter pounds, such as 25 or 25.50.'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '30');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(TargetsForm), findsNothing);

      await open(tester, goal: true);
      await tester.enterText(find.byType(TextField).first, '1000');
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final Targets t = Targets.fromJson(await store.getJson(Targets.key));
      expect((t.food, t.day, t.goal, t.by, t.other), (3000, 3, 100000, by, 500));
    });
  });
}
