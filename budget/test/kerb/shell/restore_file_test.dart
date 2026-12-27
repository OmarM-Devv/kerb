// Restoring replaces everything on the next launch, so the wrong file must be
// refused rather than swapped in.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:budget/widgets/importDB.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restore/phone.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('files that are not a database', () {
    for (final List<int> bytes in [
      <int>[],
      utf8.encode('Date,Amount,Category\n'),
      utf8.encode('SQLite format 3\u0000'),
      File('assets/icon/icon-small.png').readAsBytesSync(),
    ]) {
      expect(isWholeDatabase(Uint8List.fromList(bytes)), false);
    }
  });

  if (whyNoSqlite() case final String why) {
    test('a real backup', () {}, skip: why);
    return;
  }
  test('a real backup, whole, cut short, or from another app', () async {
    final Phone p = await Phone.start();
    final Uint8List backup = await p.backup();
    expect(isWholeDatabase(backup), true);
    expect(isWholeDatabase(await p.backup(kerbData: false)), true);
    expect(isWholeDatabase(backup.sublist(0, backup.length ~/ 2)), false);
    final Uint8List other = Uint8List.fromList(backup.sublist(0, 4096));
    other.fillRange(100, 4096, 0);
    other.buffer.asByteData().setUint32(28, 1);
    expect(isWholeDatabase(other), false);
    await p.stop();
  });
}
