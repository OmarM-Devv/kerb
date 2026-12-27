// What reaches the widgets, on a real database. Fake amounts only.

import 'dart:convert';

import 'package:budget/kerb/food/food_app.dart';
import 'package:budget/kerb/kerb_startup.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/widgets/widget_channel.dart';
import 'package:budget/kerb/widgets/widget_publisher.dart';
import 'package:budget/struct/settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restore/phone.dart';

void main() {
  final String? skip = whyNoSqlite();
  if (skip != null) {
    test('publishing', () {}, skip: skip);
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('opening Kerb saves his cash, then sends figures that include it; '
      'later edits follow by themselves', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final Phone p = await Phone.start();
    appStateSettings['hasOnboarded'] = true;
    final List<String> waiting = [
      '{"id":"A1","type":"spend","amount":750,"categoryPk":"1"}'
    ];
    final List<Map<String, dynamic>> sent = [];
    final List<String> calls = [];
    bool broken = false;
    messenger.setMockMethodCallHandler(widgetChannel, (call) async {
      calls.add(call.method);
      if (broken) throw PlatformException(code: 'broken');
      if (call.method == 'pending') return waiting;
      if (call.method == 'clear') waiting.clear();
      if (call.method == 'save') sent.add(jsonDecode(call.arguments));
      return null;
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(widgetChannel, null));
    Future<void> until(bool Function() done) async {
      for (int i = 0; i < 100 && !done(); i++) {
        await Future.delayed(const Duration(milliseconds: 100));
      }
      expect(done(), isTrue, reason: '$calls');
    }

    int eatingOut() => sent.isEmpty
        ? -1
        : (sent.last['days'] as List).first['month']['spent'] as int;

    await PaydayStore(p.store).save(const PaydaySettings(expectedIncome: 1000));
    await kerbOnAppOpen();
    await until(() => eatingOut() == 750);
    expect(calls.indexOf('clear'), lessThan(calls.indexOf('save')));
    expect(sent.last['days'][0]['safe']['daysToPayday'], greaterThan(0));
    expect(sent.last['quick']['categories'].first['name'], 'Category 1');

    // An edit anywhere in the app.
    await p.edit((await p.rows()).single.transactionPk, amount: -9);
    await until(() => eatingOut() == 900);

    // Another purchase while an earlier run is still going.
    waiting.add('{"id":"A2","type":"spend","amount":100,"categoryPk":"1"}');
    await Future.wait([kerbOnAppOpen(), kerbOnAppOpen()]);
    expect(await p.rows(), hasLength(2));
    await until(() => eatingOut() == 1000);

    // Nothing waiting: closing Kerb sends nothing. Something waiting: sends it.
    await until(() => !widgetPublisher.waiting);
    final int before = sent.length;
    await widgetPublisher.flush();
    expect(sent.length, before);
    widgetPublisher.changed();
    await widgetPublisher.flush();
    expect(sent.length, before + 1);

    // A broken native side never reaches the app.
    broken = true;
    await widgetPublisher.publish();
    await kerbOnAppOpen();
    await foodMonitor.refresh();
    await Future.delayed(const Duration(seconds: 3));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('not on other platforms', () async {
    int calls = 0;
    messenger.setMockMethodCallHandler(widgetChannel, (_) async {
      calls++;
      return null;
    });
    WidgetPublisher().start();
    await Future.delayed(const Duration(milliseconds: 1300));
    expect(calls, 0);
    messenger.setMockMethodCallHandler(widgetChannel, null);
  });
}
