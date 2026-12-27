import 'package:budget/kerb/widgets/could_have.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<String> ideas(int pounds, {Aim? fund, Aim? goal}) => [
        for (final i in swapIdeas(pounds * 100, fund: fund, goal: goal)) i.text
      ];

  test('his own targets come first', () {
    expect(
        ideas(145,
            fund: (target: 200000, left: 150000),
            goal: (target: 100000, left: 100000)).take(2),
        ['7% of your £2,000 emergency fund', '14% of your £1,000 goal']);
  });

  test('a target he has met, or nearly', () {
    expect(ideas(145, goal: (target: 100000, left: 0)), ideas(145));
    expect(ideas(145, goal: (target: 100000, left: 14000)).first,
        'The rest of your £1,000 goal');
    // Too small a share to be worth saying.
    expect(ideas(20, goal: (target: 1000000, left: 1000000)), ideas(20));
  });

  test('affordable things, whole counts, dearest first', () {
    expect(ideas(145), [
      'A pair of AirPods',
      'A new pair of trainers',
      'A return flight to Europe',
      '2 new games',
      '5 months at the gym',
    ]);
    expect(ideas(25), ['A month at the gym', '2 cinema trips']);
    expect(ideas(9), isEmpty);
    expect(ideas(0), isEmpty);
  });

  test('always something to say, never silly', () {
    for (int pounds = 10; pounds <= 3000; pounds++) {
      final all = ideas(pounds);
      expect(all, isNotEmpty, reason: '£$pounds');
      expect(all.length, lessThanOrEqualTo(5));
      expect(all.toSet().length, all.length);
      if (pounds >= 60) {
        expect(all.length, greaterThanOrEqualTo(3), reason: '£$pounds');
      }
      for (final t in all) {
        expect(t, matches(r'^(An? |[2-9] |[1-9]\d )'), reason: t);
        expect(t.length, lessThanOrEqualTo(40));
      }
    }
  });
}
