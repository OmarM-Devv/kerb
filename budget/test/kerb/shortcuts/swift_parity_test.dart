// The Shortcuts action (Swift) works out its message without opening Kerb, so
// parts of the Dart logic exist twice. Both must agree with
// swift_parity/cases.json. The Swift half needs swiftc, which CI has.
import 'dart:convert';
import 'dart:io';

import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/shortcuts/apple_pay_event.dart';
import 'package:flutter_test/flutter_test.dart';

const String _dir = 'test/kerb/shortcuts/swift_parity';

void main() {
  final Map<String, dynamic> cases =
      jsonDecode(File('$_dir/cases.json').readAsStringSync());

  test('Dart reads amounts as listed', () {
    for (final [String raw, Object? want] in cases['amounts'] as List) {
      final double? pounds = parseApplePayAmount(raw);
      final Object? got = isForeignAmount(raw)
          ? 'foreign'
          : pounds == null
              ? null
              : (-pounds * 100).round();
      expect(got, want, reason: '"$raw"');
    }
  });

  test('Dart normalises merchants as listed', () {
    for (final [String raw, String want] in cases['merchants'] as List) {
      expect(normaliseMerchant(raw), want, reason: '"$raw"');
    }
  });

  test('Dart starts weeks as listed', () {
    for (final [String now, int day, String want] in cases['weeks'] as List) {
      expect(prepWeek(DateTime.parse(now), day).key, want, reason: '$now $day');
    }
  });

  final bool swift = Process.runSync('which', ['swiftc']).exitCode == 0;
  test('Swift agrees, and its messages and queue are right', () async {
    final Directory tmp = Directory.systemTemp.createTempSync('kerb-swift');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final ProcessResult build = await Process.run('swiftc', [
      '-o',
      '${tmp.path}/parity',
      'ios/Runner/LogApplePayIntent.swift',
      '$_dir/main.swift',
    ]);
    expect(build.exitCode, 0, reason: '${build.stderr}');
    final ProcessResult run = await Process.run(
        '${tmp.path}/parity', ['$_dir/cases.json'],
        environment: {'TZ': 'Europe/London', 'HOME': tmp.path});
    expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
  },
      skip: swift && !Platform.isMacOS ? false : 'needs Swift on Linux, as in CI',
      timeout: const Timeout(Duration(minutes: 5)));
}
