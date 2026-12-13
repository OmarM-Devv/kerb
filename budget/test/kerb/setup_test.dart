import 'package:budget/kerb/setup/targets.dart';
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
}
