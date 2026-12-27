import 'package:budget/kerb/widgets/cash.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DateTime d(int day, [int hour = 12]) => DateTime(2026, 6, day, hour);
  Withdrawal out(String pk, int day, int pence,
          {int? counted, bool ours = true}) =>
      Withdrawal(
          pk: pk,
          when: d(day),
          pence: pence,
          counted: counted ?? pence,
          ours: ours);

  test('cash comes off the latest withdrawal before it, then earlier ones', () {
    final plan = CashPlan(
        [out('a', 1, 2000), out('b', 5, 1000), out('later', 9, 5000)],
        [CashSpend(d(6), 1500)]);
    expect(plan.changes, {'b': 0, 'a': 1500});
    expect(plan.inHand(d(10)), 1500 + 5000);
    expect(plan.inHand(d(6)), 1500);
  });

  test('cash from nowhere, or from too long ago, counts in full', () {
    expect(CashPlan([out('a', 5, 2000)], [CashSpend(d(4), 700)]).changes,
        isEmpty);
    expect(
        CashPlan([out('a', 1, 2000)], [CashSpend(DateTime(2026, 7, 10), 700)])
            .changes,
        isEmpty);
    // More than he took out: the rest counts.
    expect(CashPlan([out('a', 1, 2000)], [CashSpend(d(2), 2700)]).changes,
        {'a': 0});
  });

  test('planning again changes nothing, and a deleted payment goes back', () {
    final spends = [CashSpend(d(2), 700), CashSpend(d(3), 300)];
    final once = CashPlan([out('a', 1, 2000)], spends);
    expect(once.changes, {'a': 1000});
    expect(CashPlan([out('a', 1, 2000, counted: 1000)], spends).changes,
        isEmpty);
    expect(
        CashPlan([out('a', 1, 2000, counted: 1000)], [spends.last]).changes,
        {'a': 1700});
    expect(CashPlan([out('a', 1, 2000, counted: 1000)], []).changes,
        {'a': 2000});
  });

  test('a withdrawal he changed is left alone, and used up first', () {
    // He split £7 off himself. That £7 isn't taken from the other one again.
    final plan = CashPlan([
      out('a', 1, 2000),
      out('his', 2, 2000, counted: 1300, ours: false),
    ], [
      CashSpend(d(3), 900)
    ]);
    expect(plan.changes, {'a': 1800});
    // Deleted, or filed as a transfer: his cash is counted on its own.
    expect(
        CashPlan([
          out('a', 1, 2000),
          out('gone', 2, 2000, counted: 0, ours: false),
        ], [
          CashSpend(d(3), 900)
        ]).changes,
        isEmpty);
  });
}
