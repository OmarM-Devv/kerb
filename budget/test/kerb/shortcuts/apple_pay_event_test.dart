import 'package:budget/kerb/shortcuts/apple_pay_event.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseApplePayAmount', () {
    final cases = <String, double?>{
      '£3.40': -3.40,
      '3.40': -3.40,
      '3,40': -3.40,
      'GBP 3.40': -3.40,
      '-£3.40': -3.40,
      '£1,234.56': -1234.56,
      '£12': -12.0,
      '': null,
      'abc': null,
      '£0.00': null,
    };
    cases.forEach((raw, expected) {
      test('"$raw"', () {
        final double? v = parseApplePayAmount(raw);
        if (expected == null) {
          expect(v, isNull);
        } else {
          expect(v, closeTo(expected, 0.0001));
        }
      });
    });
  });

  test('URL with encoded merchant, case-insensitive params', () {
    final now = DateTime(2026, 12, 10, 12);
    final r = applePayEventFromUri(
        Uri.parse('kerb://applepay?Merchant=Costa%20Coffee&Amount=%C2%A33.40'
            '&card=Monzo'),
        now);
    expect(r.event, isNotNull);
    expect(r.event!.merchant, 'Costa Coffee');
    expect(r.event!.amount, closeTo(-3.40, 0.0001));
    expect(r.event!.card, 'Monzo');
    expect(r.event!.time, now);
    expect(r.event!.note, 'Apple Pay · Monzo');
  });

  test('URL without an amount is an error', () {
    final r = applePayEventFromUri(
        Uri.parse('kerb://applepay?merchant=Costa'), DateTime(2026));
    expect(r.event, isNull);
    expect(r.error, isNotNull);
  });

  test('queue item uses its timestamp', () {
    final r = applePayEventFromQueueItem({
      'merchant': 'Pret',
      'amount': '£2.10',
      'card': 'Monzo',
      'timestamp': '2026-07-01T12:00:00Z',
    }, DateTime(2026));
    expect(r.event!.time.toUtc(), DateTime.utc(2026, 7, 1, 12));
    expect(r.event!.source, ApplePaySource.appIntent);
  });
}
