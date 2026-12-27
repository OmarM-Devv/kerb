import 'package:budget/kerb/home/sort_sheet.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_harness.dart';

void main() {
  setUpAll(loadFonts);

  Future<List<SortAction?>> open(WidgetTester tester,
      {Choice? kind = Choice.want,
      bool guessed = true,
      bool canSort = true,
      String name = 'Corner Kitchen',
      String? category = 'Eating out',
      double scale = 1,
      Size size = const Size(390, 844)}) async {
    final List<SortAction?> picked = [];
    await pumpHome(
        tester,
        Builder(
            key: UniqueKey(),
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async => picked.add(await showSortSheet(
                        context,
                        name: name,
                        detail: '£16.00 on Mon 15 Dec',
                        kind: kind,
                        guessed: guessed,
                        canSort: canSort,
                        category: category)),
                    child: const Text('open')))),
        scale: scale,
        size: size);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return picked;
  }

  testWidgets('need or want in one tap', (tester) async {
    final picked = await open(tester);
    expect(find.textContaining('Kerb guessed this'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.text('Let Kerb decide'), findsNothing);
    await tester.tap(find.text('Need'));
    await tester.pumpAndSettle();
    expect(picked, [SortAction.need]);
    expect(find.byType(SortSheet), findsNothing);
  });

  testWidgets('his own answer can be taken back', (tester) async {
    final picked = await open(tester, guessed: false);
    await tester.tap(find.text('Let Kerb decide'));
    await tester.pumpAndSettle();
    expect(picked, [SortAction.clear]);
  });

  testWidgets('category and payment, only for one payment', (tester) async {
    final picked = await open(tester, canSort: false);
    expect(find.text('Need'), findsNothing);
    await tester.tap(find.text('Category'));
    await tester.pumpAndSettle();
    expect(picked, [SortAction.category]);
    await open(tester, category: null);
    expect(find.text('Category'), findsNothing);
    expect(find.text('Edit payment'), findsNothing);
  });

  testWidgets('fits a small phone with large text', (tester) async {
    for (final double scale in [1, 1.34, 1.35, 3.1]) {
      await open(tester,
          name: 'The Extraordinarily Long Named Restaurant of Somewhere',
          category: 'A category with a very long name indeed',
          kind: null,
          scale: scale,
          size: const Size(320, 568));
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Edit payment'));
      await tester.tap(find.text('Edit payment'));
      await tester.pumpAndSettle();
    }
  });
}
