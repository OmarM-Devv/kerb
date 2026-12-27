import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_settings_body.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_monzo.dart';

Widget host(MonzoService service) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: MonzoSettingsBody(service: service)),
      ),
    );

void main() {
  testWidgets('set up: save credentials, then Connect opens Monzo auth',
      (tester) async {
    final MonzoTestRig rig = MonzoTestRig();
    final MonzoService service = rig.service();
    await tester.pumpWidget(host(service));
    await tester.pump();

    expect(find.text('Not set up'), findsOneWidget);
    expect(find.byKey(const Key('monzo-connect')), findsNothing);
    expect(find.textContaining('only ever reads'), findsOneWidget);
    expect(find.textContaining('5 minutes'), findsOneWidget);

    final TextField secretField =
        tester.widget(find.byKey(const Key('monzo-client-secret')));
    expect(secretField.obscureText, isTrue);

    await tester.enterText(
        find.byKey(const Key('monzo-client-id')), fakeClientId);
    await tester.enterText(
        find.byKey(const Key('monzo-client-secret')), fakeClientSecret);
    await tester.tap(find.byKey(const Key('monzo-save')));
    await tester.pump();
    await tester.pump();

    expect(await rig.secrets.read(MonzoSecretKeys.clientId), fakeClientId);
    expect(
        await rig.secrets.read(MonzoSecretKeys.clientSecret), fakeClientSecret);
    expect(find.text('Ready to connect'), findsOneWidget);
    expect(find.byKey(const Key('monzo-client-secret')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('monzo-connect')));
    await tester.tap(find.byKey(const Key('monzo-connect')));
    await tester.pump();
    await tester.pump();

    expect(rig.launched, hasLength(1));
    expect(rig.launched.single.host, 'auth.monzo.com');
    expect(rig.launched.single.queryParameters['redirect_uri'],
        'kerb://monzo-auth');
    expect(find.textContaining('Waiting for the Monzo email link'),
        findsOneWidget);
    // No network calls are made just by connecting (only Safari opens).
    expect(rig.fake.requests, isEmpty);
  });

  testWidgets('first set up: one tap opens the portal, one copies the redirect',
      (tester) async {
    final MonzoTestRig rig = MonzoTestRig();
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    await tester.pumpWidget(host(rig.service()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monzo-developers')));
    await tester.tap(find.byKey(const Key('monzo-copy-redirect')));
    await tester.pumpAndSettle();
    expect(rig.launched.single.toString(), 'https://developers.monzo.com');
    expect(copied, 'kerb://monzo-auth');
  });

  testWidgets('a dead login puts Reconnect straight under the status',
      (tester) async {
    final MonzoTestRig rig = MonzoTestRig();
    await rig.fake.connect(rig.secrets);
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s
      ..approvedAt = rig.fake.now.subtract(const Duration(days: 90))
      ..lastError = 'reconnect';
    await s.save(rig.store);
    await tester.pumpWidget(host(rig.service()));
    await tester.pumpAndSettle();
    expect(find.text('Needs reconnecting'), findsOneWidget);
    expect(find.text('Reconnect Monzo'), findsOneWidget);
    expect(
        tester.getTopLeft(find.byKey(const Key('monzo-connect'))).dy,
        lessThan(tester
            .getTopLeft(find.byKey(const Key('monzo-change-credentials')))
            .dy));
  });

  testWidgets('waiting for approval: the button opens the Monzo app',
      (tester) async {
    final MonzoTestRig rig = MonzoTestRig();
    await rig.fake.connect(rig.secrets);
    await tester.pumpWidget(host(rig.service()));
    // The spinner never settles.
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const Key('monzo-open-app')));
    await tester.pump();
    expect(rig.launched.single.scheme, 'monzo');
    expect(find.text('Log in again'), findsOneWidget);
  });

  testWidgets('a payment Kerb was unsure about is listed until he decides',
      (tester) async {
    final MonzoTestRig rig = MonzoTestRig();
    await SyncReview.add(rig.store,
        const SyncReview(
            id: 'tx_1',
            text: 'Fake doubt',
            kind: ReviewKind.match,
            matchedTo: 'pk'));
    expect(syncReviewsWaiting.value, 1);
    await tester.pumpWidget(host(rig.service()));
    await tester.pumpAndSettle();
    expect(find.text('Fake doubt'), findsOneWidget);
    expect(find.text('Separate payment'), findsOneWidget);
    await tester.tap(find.byKey(const Key('monzo-review-ok-tx_1')));
    await tester.pumpAndSettle();
    expect(find.text('Fake doubt'), findsNothing);
    expect(await SyncReview.load(rig.store), isEmpty);
    expect(syncReviewsWaiting.value, 0);
  });

  testWidgets('connected: shows account, balance, Sync now and Disconnect',
      (tester) async {
    final MonzoTestRig rig = MonzoTestRig();
    await rig.fake.connect(rig.secrets);
    await rig.secrets.write(MonzoSecretKeys.accountId, fakeAccountId);
    final MonzoSyncState s = await MonzoSyncState.load(rig.store);
    s
      ..approvedAt = rig.fake.now.subtract(const Duration(days: 1))
      ..fullHistoryDone = true
      ..accountLabel = 'Current account (ending 0001)'
      ..lastSyncAt = rig.fake.now.subtract(const Duration(hours: 1))
      ..importedCount = 42;
    await s.save(rig.store);
    rig.fake.addTx(fakeTx('tx_new', rig.fake.now.subtract(const Duration(minutes: 5)),
        -250, merchant: 'Fake Kiosk'));

    final MonzoService service = rig.service();
    await tester.pumpWidget(host(service));
    for (int i = 0; i < 5; i++) {
      await tester.pump();
    }

    expect(find.text('Connected to Current account (ending 0001)'),
        findsOneWidget);
    expect(find.text('Imported: 42 transactions'), findsOneWidget);
    expect(find.textContaining('Balance: £123.45'), findsOneWidget);
    expect(find.textContaining('with pots £223.45'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('monzo-sync')));
    await tester.tap(find.byKey(const Key('monzo-sync')));
    for (int i = 0; i < 40; i++) {
      await tester.pump();
    }
    expect(find.text('Imported: 43 transactions'), findsOneWidget);
    expect(find.textContaining('1 new'), findsOneWidget);
    // Re-pulling full history is possible without re-entering the secret.
    expect(find.byKey(const Key('monzo-full-history')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('monzo-disconnect')));
    await tester.tap(find.byKey(const Key('monzo-disconnect')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monzo-disconnect-confirm')));
    for (int i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(rig.secrets.values, isEmpty);
    expect(find.text('Not set up'), findsOneWidget);
    // Imported transactions are kept.
    expect(rig.ledger.transactions, hasLength(1));
  });
}
