import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:flutter_test/flutter_test.dart';

DedupeEntry e(String id, double amount, DateTime t, String m, String source) =>
    DedupeEntry(id: id, amount: amount, time: t, merchant: m, source: source);

void main() {
  final DateTime tap = DateTime.utc(2026, 12, 10, 12, 0);

  test('Apple Pay log matches the later Monzo transaction', () {
    final applePay = e('a1', -3.40, tap, 'Costa Coffee', 'applePay');
    final monzo = e('tx_1', -3.40, tap.add(const Duration(seconds: 20)),
        'COSTA COFFEE #1234 LONDON', 'monzo');
    expect(findDuplicate(monzo, [applePay])?.id, 'a1');
    expect(findDuplicate(applePay, [monzo])?.id, 'tx_1');
  });

  test('different amount does not match', () {
    final applePay = e('a1', -3.40, tap, 'Costa', 'applePay');
    final monzo = e('tx_1', -3.45, tap, 'Costa', 'monzo');
    expect(findDuplicate(monzo, [applePay]), isNull);
  });

  test('outside the time window does not match', () {
    final applePay = e('a1', -3.40, tap, 'Costa', 'applePay');
    final monzo =
        e('tx_1', -3.40, tap.add(const Duration(hours: 37)), 'Costa', 'monzo');
    expect(findDuplicate(monzo, [applePay]), isNull);
  });

  test('unrelated merchant does not match', () {
    final applePay = e('a1', -5.00, tap, 'Tesco', 'applePay');
    final monzo = e('tx_1', -5.00, tap, 'Greggs', 'monzo');
    expect(findDuplicate(monzo, [applePay]), isNull);
  });

  test('same source never dedupes (two real coffees)', () {
    final m1 = e('tx_1', -3.40, tap, 'Costa', 'monzo');
    final m2 = e('tx_2', -3.40, tap.add(const Duration(minutes: 5)), 'Costa',
        'monzo');
    expect(findDuplicate(m2, [m1]), isNull);
  });

  test('closest in time wins and matched ids are skipped', () {
    final a1 = e('a1', -3.40, tap, 'Costa', 'applePay');
    final a2 = e('a2', -3.40, tap.add(const Duration(hours: 2)), 'Costa',
        'applePay');
    final monzo =
        e('tx_1', -3.40, tap.add(const Duration(hours: 2, minutes: 1)), 'Costa',
            'monzo');
    expect(findDuplicate(monzo, [a1, a2])?.id, 'a2');
    expect(
        findDuplicate(monzo, [a1, a2], alreadyMatchedIds: {'a2'})?.id, 'a1');
  });

  test('empty merchant on one side still matches on amount and time', () {
    final applePay = e('a1', -12.00, tap, '', 'applePay');
    final monzo = e('tx_1', -12.00, tap, 'Uber', 'monzo');
    expect(findDuplicate(monzo, [applePay])?.id, 'a1');
  });

  test('timezone offsets compare as instants (BST local vs UTC)', () {
    final local = DateTime.parse('2026-07-01T13:00:00+01:00');
    final applePay = e('a1', -2.00, local, 'Pret', 'applePay');
    final monzo = e('tx_1', -2.00, DateTime.utc(2026, 7, 1, 12, 0, 30),
        'PRET A MANGER', 'monzo');
    expect(findDuplicate(monzo, [applePay])?.id, 'a1');
  });

  test('short names and filler words do not make two shops the same', () {
    for (final (String a, String b) in [
      ('EE', 'Costa Coffee'),
      ('BP', 'Webpals'),
      ('M&S', 'Williams Bros'),
      ('Marks and Spencer', 'Bath and Body Works'),
      ('Booking.com', 'Amazon.com'),
      ('Made for You', 'Toys for All'),
    ]) {
      expect(merchantsSimilar(a, b), isFalse, reason: '$a / $b');
      expect(merchantsSimilar(b, a), isFalse, reason: '$b / $a');
    }
    for (final (String a, String b) in [
      ('EE', 'EE Limited'),
      ('BP', 'BP Connect Hythe'),
      ('M&S', 'M&S Simply Food'),
      ('H&M', 'HM'),
      ('Amazon', 'AMZN AMAZON.CO.UK'),
      ('Sainsburys', "Sainsbury's Local"),
      ('Tesco Express', 'TESCOEXPRESS 1234'),
    ]) {
      expect(merchantsSimilar(a, b), isTrue, reason: '$a / $b');
      expect(merchantsSimilar(b, a), isTrue, reason: '$b / $a');
    }
  });

  test('normaliseMerchant strips processor prefixes and noise', () {
    expect(normaliseMerchant('SQ *BLUE BOTTLE #22'), 'blue bottle');
    expect(normaliseMerchant('Tesco Stores Ltd'), 'tesco');
    expect(merchantsSimilar('TFL TRAVEL CH', 'TfL'), isTrue);
  });
}
