import 'package:budget/kerb/caps/caps_page.dart';
import 'package:budget/kerb/caps/notifications_off.dart';
import 'package:budget/kerb/food/food_card.dart';
import 'package:budget/kerb/savings/savings_page.dart';
import 'package:budget/struct/initializeNotifications.dart';
import 'package:budget/struct/notificationsGlobal.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('each notification has its own page', () {
    expect(kerbNotificationPage('kerbPrep'), isA<FoodPage>());
    expect(kerbNotificationPage('kerbFood'), isA<FoodPage>());
    expect(kerbNotificationPage('kerbCaps'), isA<CapsPage>());
    expect(kerbNotificationPage('kerbPayday/2026-12-24'), isA<SavingsPage>());
    expect(kerbNotificationPage('addTransaction'), isNull);
  });

  testWidgets('a tapped alert opens over a page that is already open',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigatorKey, home: const Text('home')));
    navigatorKey.currentState!
        .push(MaterialPageRoute<void>(builder: (_) => const Text('settings')));
    await tester.pumpAndSettle();
    notificationPayload = 'kerbFood';
    expect(await runNotificationPayLoads(null), isTrue);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(FoodPage), findsOneWidget);
    expect(notificationPayload, isNull);
  });

  testWidgets('says when notifications are off, until they are on',
      (tester) async {
    bool? on = false;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: NotificationsOffNote(
                allowed: () async => on, turnOn: () async => on = true))));
    await tester.pump();
    expect(find.textContaining('Notifications are off'), findsOneWidget);
    await tester.tap(find.text('Turn on'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Notifications are off'), findsNothing);
  });

  testWidgets('says nothing when it cannot tell', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: NotificationsOffNote(allowed: () async => null))));
    await tester.pump();
    expect(find.byType(ListTile), findsNothing);
  });
}
