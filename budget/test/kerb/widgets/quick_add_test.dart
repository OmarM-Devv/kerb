// Cash tapped into the QuickAdd widget, on a real database with a fake Monzo
// and a fake widget. Fake names and amounts only.

import 'dart:convert';

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/widgets/cash_app.dart';
import 'package:budget/kerb/widgets/widget_channel.dart';
import 'package:budget/kerb/widgets/widget_publisher.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restore/phone.dart';

void main() {
  final String? skip = whyNoSqlite();
  if (skip != null) {
    test('QuickAdd', () {}, skip: skip);
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  late Phone p;
  late List<String> waiting;

  /// Dies as this id is cleared, like Kerb being closed.
  String? dieAt;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    p = await Phone.start();
    waiting = [];
    dieAt = null;
    messenger.setMockMethodCallHandler(widgetChannel, (call) async {
      if (call.method == 'pending') return waiting;
      if (call.method == 'clear') {
        if (call.arguments == dieAt) throw PlatformException(code: 'killed');
        waiting.removeWhere(
            (w) => w.contains('"id":${jsonEncode(call.arguments)}'));
      }
      return null;
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(widgetChannel, null);
    await p.stop();
  });

  void tapIn(String id, int pence, String category, DateTime at) =>
      waiting.add(jsonEncode({
        'id': id,
        'type': 'spend',
        'amount': pence,
        'categoryPk': category,
        'at': at.toUtc().toIso8601String()
      }));
  Future<int> drain({List<String>? said}) => drainQuickAdds(
      clock: () => p.now, tell: (a, b) => said?.add('$a. $b'));

  /// "Category 1 (cash) -750", in date order.
  Future<List<String>> rows() async => [
        for (final t in (await p.rows())
          ..sort((a, b) => a.dateCreated.compareTo(b.dateCreated)))
          '${t.name} ${(t.amount * 100).round()}'
      ];

  void cashMachine(String id, DateTime at, int pence) => p.bank.addTx(
      fakeTx(id, at, -pence, merchant: 'Fake Cash Machine', category: 'cash'));

  test('saved once, at the time he tapped, in the category and Cash account',
      () async {
    final at = p.now.subtract(const Duration(hours: 5));
    tapIn('A1', 750, '1', at);
    expect(await drain(), 1);
    expect(waiting, isEmpty);
    final Transaction t = (await p.rows()).single;
    expect((t.name, t.amount, t.categoryFk), ('Category 1 (cash)', -7.5, '1'));
    expect(t.dateCreated.toUtc(), at);
    expect((t.paid, t.income, t.methodAdded), (true, false, null));
    expect((await database.getWalletInstance(t.walletFk)).name, 'Cash');
    expect(t.walletFk, await cashAccountPk());
    // The next one uses the same account.
    tapIn('A2', 100, '1', at);
    await drain();
    expect((await p.rows()).map((t) => t.walletFk).toSet(), hasLength(1));
  });

  test('closed between saving and clearing: not added twice', () async {
    tapIn('A1', 750, '1', p.now);
    tapIn('A2', 200, '3', p.now);
    dieAt = 'A1';
    expect(await drain(), 2);
    expect(waiting, hasLength(1));
    expect(await drain(), 0);
    dieAt = null;
    expect(await drain(), 0);
    expect(waiting, isEmpty);
    expect(await p.rows(), hasLength(2));
  });

  test('deleted in Kerb before it could be cleared: stays deleted', () async {
    tapIn('A1', 750, '1', p.now);
    dieAt = 'A1';
    await drain();
    await database.deleteTransaction((await p.rows()).single.transactionPk);
    dieAt = null;
    await drain();
    expect(await p.rows(), isEmpty);
    expect(waiting, isEmpty);
  });

  test('a deleted category: kept, filed elsewhere, and he is told', () async {
    final said = <String>[];
    tapIn('A1', 750, 'gone', p.now);
    expect(await drain(said: said), 1);
    expect(await rows(), ['Category 3 (cash) -750']);
    expect(said, [
      '£7.50 cash is in Category 3. The category you picked has been deleted.'
    ]);
  });

  test('no categories at all: waits rather than losing it', () async {
    await database.delete(database.categories).go();
    tapIn('A1', 750, '1', p.now);
    expect(await drain(), 0);
    expect(waiting, hasLength(1));
  });

  test('rubbish is thrown away, never saved', () async {
    waiting.addAll([
      '{"id":"zero","type":"spend","amount":0,"categoryPk":"1"}',
      '{"id":"minus","type":"spend","amount":-500,"categoryPk":"1"}',
      '{"id":"text","type":"spend","amount":"750","categoryPk":"1"}',
      '{"id":"huge","type":"spend","amount":99999999999,"categoryPk":"1"}',
      '{"id":"other","type":"pay","amount":750,"categoryPk":"1"}',
    ]);
    expect(await drain(), 0);
    expect(waiting, isEmpty);
    waiting.addAll(['not json', '[]', '{"amount":750}', '{"id":""}']);
    expect(await drain(), 0);
    expect(await p.rows(), isEmpty);
    // No date, or a clock that's ahead: now.
    waiting
      ..clear()
      ..add('{"id":"A1","type":"spend","amount":750,"categoryPk":"1"}');
    tapIn('A2', 100, '1', p.now.add(const Duration(days: 3)));
    expect(await drain(), 2);
    expect((await p.rows()).map((t) => t.dateCreated.toUtc()).toSet(), {p.now});
  });

  test('kept while a restored backup is waiting', () async {
    await kerbMarkRestorePending(p.store);
    tapIn('A1', 750, '1', p.now);
    expect(await drain(), 0);
    expect(waiting, hasLength(1));
    await kerbClearRestorePending(p.store);
    expect(await drain(), 1);
  });

  group('cash machine money', () {
    test('is counted once, whichever comes in first', () async {
      final noon = p.now.subtract(const Duration(hours: 5));
      cashMachine('tx_atm', noon, 2000);
      tapIn('A1', 750, '1', noon.add(const Duration(hours: 1)));
      // He opens Kerb: the widget first, then Monzo.
      await drain();
      expect(await p.total(), -750);
      await p.run();
      await settleCash(p.now);
      expect(await rows(),
          ['Fake Cash Machine -1250', 'Category 1 (cash) -750']);
      expect(await p.total(), p.bankTotal());

      // The other way round.
      tapIn('A2', 250, '4', p.now);
      await drain();
      expect(await p.total(), p.bankTotal());
      expect(await settleCash(p.now), 1000);

      // More syncs, and nothing for him to check.
      await p.run();
      await settleCash(p.now);
      expect(await p.total(), p.bankTotal());
      expect(await p.reviews(), isEmpty);
    });

    test('safe to spend does not fall twice', () async {
      const pay = PaydaySettings(expectedIncome: 1000);
      Future<double> left() async => computeSafeToSpend(
              pay,
              await const DbKerbSources()
                  .getRange(budgetFetchRange(pay, p.now.toLocal())),
              p.now.toLocal())
          .remaining;
      cashMachine('tx_atm', p.now, 2000);
      await p.run();
      expect(await left(), 980);
      tapIn('A1', 750, '1', p.now);
      await drain();
      expect(await left(), 980);
      // Cash he had anyway does count.
      tapIn('A2', 5000, '1', p.now);
      await drain();
      expect(await left(), 1000 - 57.5);
    });

    test('changing or deleting the cash payment puts it back', () async {
      cashMachine('tx_atm', p.now, 2000);
      await p.run();
      tapIn('A1', 750, '1', p.now);
      await drain();
      final pk = (await p.rows())
          .firstWhere((t) => t.name.contains('(cash)'))
          .transactionPk;
      await p.edit(pk, amount: -5);
      await settleCash(p.now);
      expect(await rows(), contains('Fake Cash Machine -1500'));
      await database.deleteTransaction(pk);
      await settleCash(p.now);
      expect(await rows(), ['Fake Cash Machine -2000']);
    });

    test('his own changes to a withdrawal are never touched', () async {
      cashMachine('tx_atm', p.now, 2000);
      await p.run();
      final atm = await p.pkOf('tx_atm');
      await p.edit(atm, amount: -12);
      tapIn('A1', 750, '1', p.now);
      await drain();
      expect(await rows(), contains('Fake Cash Machine -1200'));
      // Filed as a transfer, it isn't spending, so the cash counts in full.
      await p.edit(atm, amount: -20, cat: '0');
      await settleCash(p.now);
      expect((await rows()).toSet(),
          {'Fake Cash Machine -2000', 'Category 1 (cash) -750'});
    });

    test('closed halfway through at any point: comes right next time',
        () async {
      final mortal = MortalStore();
      for (int at = 1; at < 40; at++) {
        await p.stop();
        p = await Phone.start();
        cashMachine('tx_a', p.now.subtract(const Duration(days: 1)), 1000);
        cashMachine('tx_b', p.now, 1000);
        await p.run();
        tapIn('A$at', 1500, '1', p.now);
        mortal
          ..killAt = null
          ..values.clear()
          ..values.addAll(p.rig.store.values)
          ..writes = 0
          ..killAt = at;
        KerbStore.instance = mortal;
        bool died = false;
        try {
          await drain();
          died = waiting.isNotEmpty;
          await settleCash(p.now);
        } on Killed {
          died = true;
        }
        final bool reached = mortal.writes >= at;
        mortal.killAt = null;
        await drain();
        await settleCash(p.now);
        expect(waiting, isEmpty);
        expect(await p.total(), p.bankTotal(), reason: 'write $at, $died');
        if (!reached) return;
      }
      fail('never got to the end');
    });

    test('survives a backup and restore', () async {
      cashMachine('tx_atm', p.now, 2000);
      await p.run();
      tapIn('A1', 750, '1', p.now);
      await drain();
      await p.restore(await p.backup());
      await p.run();
      await settleCash(p.now);
      expect((await rows()).toSet(),
          {'Fake Cash Machine -1250', 'Category 1 (cash) -750'});
      final pk = (await p.rows())
          .firstWhere((t) => t.name.contains('(cash)'))
          .transactionPk;
      await database.deleteTransaction(pk);
      await settleCash(p.now);
      expect(await rows(), ['Fake Cash Machine -2000']);
    });

    test('cash he kept in his own Cash account before is left as it was',
        () async {
      final old = await database.getWalletFromRowId(
          await database.createOrUpdateWallet(
              (await database.getWalletInstance('0')).copyWith(
                  walletPk: '-1', name: 'cash'),
              insert: true));
      cashMachine('tx_atm', p.now, 2000);
      await p.run();
      await database.createOrUpdateTransaction(
          (await p.rows()).first.copyWith(
              transactionPk: 'mine',
              name: 'My cash',
              amount: -3,
              walletFk: old.walletPk),
          insert: true);
      tapIn('A1', 750, '1', p.now);
      await drain();
      expect(await cashAccountPk(), old.walletPk);
      expect(await rows(), contains('Fake Cash Machine -1250'));
    });
  });

  test('never taken for a card payment on an ordinary sync', () async {
    p.bank.addTx(fakeTx('tx_old', p.now.subtract(const Duration(days: 2)), -1,
        merchant: 'Fake Shop'));
    await p.run();
    tapIn('A1', 750, '1', p.now);
    await drain();
    p.bank.addTx(fakeTx('tx_card', p.now, -750, merchant: 'Fake Trainers'));
    await p.run();
    expect(await rows(), hasLength(3));
    expect(await p.total(), -1501);
  });

  test('nor on a full import, or after a restore lost the links', () async {
    tapIn('A1', 750, '1', p.now);
    await drain();
    p.bank.addTx(fakeTx('tx_card', p.now, -750, merchant: 'Fake Trainers'));
    await p.run(full: true);
    expect(await p.total(), -1500);
    expect(await p.reviews(), isEmpty);
    await p.restore(await p.backup(kerbData: false));
    await p.approve();
    await p.run(full: true);
    expect(await p.total(), -1500);
  });

  test('cash never comes off the Monzo balance', () async {
    tapIn('A1', 1000, '1', p.now);
    await drain();
    final txns = await const DbKerbSources().getRange(DateRange(
        p.now.subtract(const Duration(days: 2)),
        p.now.add(const Duration(days: 1))));
    expect(txns.single.isCash, isTrue);
    expect(
        LastBalance(
                pence: 30000,
                at: p.now.subtract(const Duration(hours: 1)).toUtc())
            .availablePence(txns),
        30000);
  });

  test('how often he types into each category', () async {
    tapIn('A1', 750, '4', p.now);
    tapIn('A2', 750, '4', p.now);
    await drain();
    p.bank.addTx(fakeTx('tx_1', p.now, -100, merchant: 'Fake Shop'));
    await p.run();
    final uses = {
      for (final c in await loadQuickChoices(p.now)) c.info.pk: c.uses
    };
    expect((uses['4'], uses['3'], uses['1']), (2, 0, 0));
    expect(uses.containsKey('0') || uses.containsKey('11'), isFalse);
  });
}
