import 'package:budget/kerb/kerb_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ({int? pence, String? category}) add(String query) =>
      addLinkValues(Uri.parse('kerb://add$query'));

  test('kerb://add takes sensible values only', () {
    expect(add('?amount=750&category=3'), (pence: 750, category: '3'));
    expect(add(''), (pence: null, category: null));
    expect(add('?amount=1000000'), (pence: 1000000, category: null));
    for (final bad in [
      '0', '-750', '+750', '7.50', '1e9', '1000001', '99999999999999999999999',
      '0x10', ' 750', 'NaN', '£5', '750;drop', '' //
    ]) {
      expect(add('?amount=${Uri.encodeQueryComponent(bad)}').pence, isNull,
          reason: bad);
    }
    expect(add('?category=${'x' * 5000}').category, isNull);
    expect(add('?amount=%zz&category=%E0%A4').pence, isNull);
  });

  test('other apps\' links and unknown routes are not Kerb\'s', () async {
    expect(await kerbHandleAppLink(null, Uri.parse('https://add?amount=1')),
        isFalse);
    expect(await kerbHandleAppLink(null, Uri.parse('kerb://delete')), isFalse);
  });

  testWidgets('going home closes pages, but not over a page that objects',
      (tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
        navigatorKey: key, home: const Text('home')));
    void push(Widget page) =>
        key.currentState!.push(MaterialPageRoute<void>(builder: (_) => page));
    Future<bool> close() async {
      final done = closeOpenPages(key.currentState);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      return done;
    }

    push(const Text('one'));
    push(const Text('two'));
    await tester.pumpAndSettle();
    expect(await close(), isTrue);
    expect(find.text('home'), findsOneWidget);

    push(const PopScope(canPop: false, child: Text('half typed')));
    push(const Text('two'));
    await tester.pumpAndSettle();
    expect(await close(), isFalse);
    expect(find.text('half typed'), findsOneWidget);
  });
}
