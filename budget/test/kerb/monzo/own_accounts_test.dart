// Regression: transfers to his own accounts at other banks (another current
// account, a crypto exchange top-up) were imported as spending.

import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/own_accounts.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_monzo.dart';

void main() {
  group('OwnAccounts.matches', () {
    const own = OwnAccounts(
        payees: ['Fake Exchange', 'Fake Bank'], ownerNames: ['Alex Fakename']);

    test('payees on his list, in any case or with company suffixes', () {
      expect(own.matches('FAKE EXCHANGE LTD', isTransfer: false), isTrue);
      expect(own.matches('fake bank', isTransfer: true), isTrue);
      expect(own.matches('Fake Banking Cafe', isTransfer: false), isFalse);
    });

    test('his own name on a transfer, not a sibling or a shop', () {
      expect(own.matches('MR ALEX FAKENAME', isTransfer: true), isTrue);
      expect(own.matches('A FAKENAME', isTransfer: true), isFalse);
      expect(own.matches('SAM FAKENAME', isTransfer: true), isFalse);
      expect(own.matches('Alex Fakename Bakery', isTransfer: false), isFalse);
    });

    test('parse splits lines and commas and drops blanks and repeats', () {
      expect(OwnAccounts.parse('Fake Bank\n, fake bank,\nFake Exchange \n'),
          ['Fake Bank', 'Fake Exchange']);
    });
  });

  group('sync', () {
    late MonzoTestRig rig;
    late DateTime now;

    setUp(() async {
      rig = MonzoTestRig();
      now = rig.fake.now;
      rig.fake.accounts.first['owners'] = [
        {'user_id': fakeUserId, 'preferred_name': 'Alex Fakename'}
      ];
      await rig.fake.connect(rig.secrets);
      final MonzoSyncState s = await MonzoSyncState.load(rig.store);
      s.approvedAt = now.subtract(const Duration(minutes: 1));
      await s.save(rig.store);
    });

    Map<String, dynamic> transfer(String id, int pence, String who) => fakeTx(
        id, now.subtract(const Duration(days: 1)), pence,
        category: 'transfers',
        description: who,
        scheme: 'payport_faster_payments',
        counterparty: {'name': who, 'account_id': 'acc_ELSEWHERE'});

    Future<String> categoryOf(String id) async => rig.ledger
        .transactions[(await MonzoImportMap.load(rig.store)).records[id]!.pk]!
        .categoryPk;

    test('moves to his own accounts go to the balance-correction category',
        () async {
      await OwnAccounts.savePayees(rig.store, ['Fake Exchange']);
      rig.fake
        ..addTx(transfer('tx_self', -30000, 'MR ALEX FAKENAME'))
        ..addTx(transfer('tx_back', 10000, 'ALEX FAKENAME'))
        ..addTx(fakeTx('tx_x', now.subtract(const Duration(hours: 20)), -5000,
            merchant: 'Fake Exchange', category: 'finances'))
        ..addTx(transfer('tx_sib', -2000, 'SAM FAKENAME'));
      await rig.sync.run();
      expect(await categoryOf('tx_self'), '0');
      expect(await categoryOf('tx_back'), '0');
      expect(await categoryOf('tx_x'), '0');
      expect(await categoryOf('tx_sib'), isNot('0'));
    });

    test('adding a payee later re-files earlier imports on the next sync',
        () async {
      rig.fake.addTx(transfer('tx_old', -40000, 'FAKE BANK'));
      await rig.sync.run();
      expect(await categoryOf('tx_old'), isNot('0'));

      await OwnAccounts.savePayees(rig.store, ['Fake Bank']);
      rig.fake.now = now.add(const Duration(hours: 1));
      final MonzoSyncResult r = await rig.sync.run();
      expect(r.ownMoved, 1);
      expect(await categoryOf('tx_old'), '0');
      // And it isn't "learned" as a correction.
      expect(r.learned, 0);
    });
  });
}
