import 'dart:convert';

import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'monzo/fake_monzo.dart';

void main() {
  late MonzoTestRig rig;

  setUp(() async {
    rig = MonzoTestRig();
    await rig.fake.connect(rig.secrets);
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s.approvedAt = rig.fake.now.subtract(const Duration(minutes: 1));
    await s.save(rig.store);
    rig.fake.addTx(fakeTx('tx_1',
        rig.fake.now.subtract(const Duration(days: 2)), -500,
        merchant: 'Fake Shop'));
  });

  test("Kerb's settings and import map come back on a new install", () async {
    await rig.store.setString('payday.settings', '{"day":28}');
    await rig.sync.run();
    final String saved = await encodeKerbState(rig.store);

    final InMemoryKerbStore fresh = InMemoryKerbStore();
    expect(await applyKerbState(fresh, saved), isTrue);
    expect(fresh.values['payday.settings'], '{"day":28}');
    expect((await MonzoImportMap.load(fresh)).records.keys, ['tx_1']);
  });

  test('a backup never holds Monzo tokens or secrets', () async {
    await rig.sync.run();
    // Even if something put one in the wrong store.
    await rig.store.setString('monzo.access_token', 'fake-access-1');
    await rig.store.setString('kerb.monzo.client_secret', 'x');
    final String saved = await encodeKerbState(rig.store);
    expect(rig.secrets.values, isNotEmpty);
    for (final MapEntry<String, String> e in rig.secrets.values.entries) {
      expect(saved, isNot(contains(e.key)));
      expect(saved, isNot(contains(e.value)));
    }
  });

  test('restoring replaces what was here but keeps this phone logged in',
      () async {
    await rig.store.setString('caps.list', 'old');
    final MonzoSyncState before = await MonzoSyncState.load(rig.store);
    before
      ..approvedAt = DateTime.utc(2026, 1, 1)
      ..lastError = 'reconnect';
    await before.save(rig.store);
    final String saved = await encodeKerbState(rig.store);

    before
      ..approvedAt = DateTime.utc(2026, 12, 1)
      ..lastError = null
      ..lastTransactionAt = DateTime.utc(2026, 12, 9);
    await before.save(rig.store);
    await rig.store.setString('caps.list', 'new');
    await rig.store.setString('added.later', 'x');

    await applyKerbState(rig.store, saved);
    expect(rig.store.values['caps.list'], 'old');
    expect(rig.store.values, isNot(contains('added.later')));
    final MonzoSyncState after = await MonzoSyncState.load(rig.store);
    expect(after.approvedAt, DateTime.utc(2026, 12, 1));
    expect(after.lastError, isNull);
    // Sync state goes back with the database.
    expect(after.lastTransactionAt, isNull);
  });

  test('an old backup without Kerb data changes nothing', () async {
    await rig.store.setString('payday.settings', '{"day":28}');
    final Map<String, String> before = {...rig.store.values};
    for (final String? json in [null, '', 'not json', '[]', '{"theme":"x"}']) {
      expect(await applyKerbState(rig.store, json), isFalse);
      expect(rig.store.values, before);
    }
  });

  test('no sync between restoring and restarting', () async {
    await kerbMarkRestorePending(rig.store);
    final MonzoService service = rig.service();
    expect(await service.syncNow(), isNull);
    expect(rig.fake.requests, isEmpty);
    expect(service.status.value.message, contains('reopen Kerb'));
    // The mark itself doesn't travel.
    expect(jsonDecode(await encodeKerbState(rig.store))['values'],
        isNot(contains('restore.pending')));

    await kerbClearRestorePending(rig.store);
    expect((await service.syncNow())!.inserted, 1);
  });

  test('the real store lists only its own keys', () async {
    SharedPreferences.setMockInitialValues(
        {'kerb.caps.list': 'a', 'userSettings': 'b', 'kerb.n': 1});
    expect(await SharedPrefsKerbStore().readAll(), {'caps.list': 'a'});
  });
}
