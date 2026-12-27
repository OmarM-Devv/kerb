import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_monzo.dart';

void main() {
  late MonzoTestRig rig;
  setUp(() => rig = MonzoTestRig());

  group('OAuth', () {
    test('auth URL has client id, redirect, code and a persisted random state',
        () async {
      await rig.api.saveClientCredentials(fakeClientId, fakeClientSecret);
      final Uri url =
          await rig.api.buildAuthUrl(redirectUri: MonzoRedirect.appScheme);
      expect(url.scheme, 'https');
      expect(url.host, 'auth.monzo.com');
      expect(url.path, '/');
      expect(url.queryParameters['client_id'], fakeClientId);
      expect(url.queryParameters['redirect_uri'], 'kerb://monzo-auth');
      expect(url.queryParameters['response_type'], 'code');
      final String state = url.queryParameters['state']!;
      expect(state.length, greaterThanOrEqualTo(24));
      expect(await rig.secrets.read(MonzoSecretKeys.oauthState), state);
      final Uri again =
          await rig.api.buildAuthUrl(redirectUri: MonzoRedirect.appScheme);
      expect(again.queryParameters['state'], isNot(state));
      expect(url.queryParameters.containsKey('client_secret'), isFalse);
    });

    test('auth URL needs credentials', () async {
      expect(rig.api.buildAuthUrl(redirectUri: MonzoRedirect.appScheme),
          throwsA(isA<MonzoNotConfigured>()));
    });

    test('redirect with wrong state is rejected without a token call',
        () async {
      await rig.api.saveClientCredentials(fakeClientId, fakeClientSecret);
      await rig.api.buildAuthUrl(redirectUri: MonzoRedirect.appScheme);
      await expectLater(
        rig.api.completeAuth(
            Uri.parse('kerb://monzo-auth?code=fake-auth-code&state=forged'),
            redirectUri: MonzoRedirect.appScheme),
        throwsA(isA<MonzoAuthRedirectError>()),
      );
      expect(rig.fake.requests, isEmpty);
      expect(await rig.api.hasTokens(), isFalse);
    });

    test('code exchange posts the right form and stores tokens', () async {
      await rig.api.saveClientCredentials(fakeClientId, fakeClientSecret);
      final Uri url =
          await rig.api.buildAuthUrl(redirectUri: MonzoRedirect.appScheme);
      final String state = url.queryParameters['state']!;
      await rig.api.completeAuth(
          Uri.parse('kerb://monzo-auth?code=fake-auth-code&state=$state'),
          redirectUri: MonzoRedirect.appScheme);

      expect(rig.fake.requests, hasLength(1));
      final r = rig.fake.requests.single;
      expect(r.method, 'POST');
      expect(r.url.toString(), 'https://api.monzo.com/oauth2/token');
      expect(r.bodyFields, {
        'grant_type': 'authorization_code',
        'client_id': fakeClientId,
        'client_secret': fakeClientSecret,
        'redirect_uri': 'kerb://monzo-auth',
        'code': 'fake-auth-code',
      });
      expect(await rig.secrets.read(MonzoSecretKeys.accessToken),
          rig.fake.validAccessToken);
      expect(await rig.secrets.read(MonzoSecretKeys.refreshToken),
          rig.fake.validRefreshToken);
      expect(await rig.secrets.read(MonzoSecretKeys.userId), fakeUserId);
      expect(
          DateTime.parse(
              (await rig.secrets.read(MonzoSecretKeys.expiresAt))!),
          rig.fake.now.add(const Duration(seconds: 21600)));
      // State is single use.
      expect(await rig.secrets.read(MonzoSecretKeys.oauthState), isNull);
    });

    test('redirect carrying an error is reported', () async {
      await rig.api.saveClientCredentials(fakeClientId, fakeClientSecret);
      await rig.api.buildAuthUrl(redirectUri: MonzoRedirect.appScheme);
      expect(
          rig.api.completeAuth(
              Uri.parse('kerb://monzo-auth?error=access_denied'),
              redirectUri: MonzoRedirect.appScheme),
          throwsA(isA<MonzoAuthRedirectError>()));
    });

    test('refreshes before expiry', () async {
      await rig.fake.connect(rig.secrets, validFor: const Duration(seconds: 30));
      final String oldRefresh = rig.fake.validRefreshToken!;
      final MonzoWhoAmI who = await rig.api.whoAmI();
      expect(who.authenticated, isTrue);
      expect(rig.fake.requests.map((r) => r.method).toList(), ['POST', 'GET']);
      expect(rig.fake.requests.first.bodyFields['grant_type'], 'refresh_token');
      expect(rig.fake.requests.first.bodyFields['refresh_token'], oldRefresh);
      expect(await rig.secrets.read(MonzoSecretKeys.refreshToken),
          rig.fake.validRefreshToken);
    });

    test('refreshes once on 401 and retries', () async {
      await rig.fake.connect(rig.secrets);
      rig.fake.revokeAccessToken();
      final List<MonzoAccount> accounts = await rig.api.listAccounts();
      expect(accounts, isNotEmpty);
      expect(rig.fake.requests.map((r) => '${r.method} ${r.url.path}').toList(),
          ['GET /accounts', 'POST /oauth2/token', 'GET /accounts']);
    });

    test('dead refresh token -> MonzoAuthExpired and tokens removed', () async {
      await rig.fake.connect(rig.secrets);
      rig.fake.revokeAccessToken();
      rig.fake.refreshFails = true;
      await expectLater(rig.api.listAccounts(), throwsA(isA<MonzoAuthExpired>()));
      expect(await rig.api.hasTokens(), isFalse);
      // Client credentials are kept so reconnecting is one tap.
      expect(await rig.api.hasClientCredentials(), isTrue);
    });

    test('concurrent refreshes share one token call', () async {
      await rig.fake.connect(rig.secrets, validFor: Duration.zero);
      await Future.wait([rig.api.whoAmI(), rig.api.whoAmI()]);
      expect(
          rig.fake.requests.where((r) => r.method == 'POST'), hasLength(1));
    });
  });

  group('endpoints', () {
    setUp(() => rig.fake.connect(rig.secrets));

    test('403 before approval is MonzoInsufficientPermissions', () async {
      rig.fake.approved = false;
      await expectLater(
        rig.api.listAccounts(),
        throwsA(isA<MonzoInsufficientPermissions>().having(
            (e) => e.code, 'code', 'forbidden.insufficient_permissions')),
      );
      // whoami still answers.
      expect((await rig.api.whoAmI()).authenticated, isTrue);
    });

    test('accounts, balance and pots parse', () async {
      final List<MonzoAccount> accounts = await rig.api.listAccounts();
      expect(accounts, hasLength(3));
      expect(accounts.first.isCurrentAccount, isTrue);
      expect(accounts.first.label, 'Current account (ending 0001)');
      expect(accounts[1].closed, isTrue);
      final MonzoBalance b = await rig.api.getBalance(fakeAccountId);
      expect(b.balancePence, 12345);
      expect(b.totalBalancePence, 22345);
      final List<MonzoPot> pots = await rig.api.listPots(fakeAccountId);
      expect(pots.map((p) => p.name), ['Fake savings', 'Old']);
      expect(rig.fake.requestsTo('/pots').single.url.queryParameters,
          {'current_account_id': fakeAccountId});
    });

    test('transaction parsing incl. merchant expand and fallbacks', () {
      final MonzoTransaction expanded = MonzoTransaction.fromJson(fakeTx(
          'tx_1', DateTime.utc(2026, 1, 2, 3, 4, 5), -350,
          merchant: 'Fake Coffee Co', category: 'eating_out'));
      expect(expanded.amount, -3.5);
      expect(expanded.title, 'Fake Coffee Co');
      expect(expanded.merchant!.id, 'merch_1');
      expect(expanded.category, 'eating_out');
      expect(expanded.isDeclined, isFalse);
      expect(expanded.isSettled, isTrue);
      expect(expanded.created, DateTime.utc(2026, 1, 2, 3, 4, 5));

      // Not expanded: merchant is just an id string.
      final MonzoTransaction plain = MonzoTransaction.fromJson({
        ...fakeTx('tx_2', DateTime.utc(2026), -100,
            counterparty: {'name': 'Fake Person'}),
        'merchant': 'merch_000FAKE',
      });
      expect(plain.merchant, isNull);
      expect(plain.title, 'Fake Person');

      final MonzoTransaction bare = MonzoTransaction.fromJson({
        ...fakeTx('tx_3', DateTime.utc(2026), -100,
            description: 'FAKE DIRECT DEBIT', declineReason: 'INSUFFICIENT_FUNDS',
            settled: false),
      });
      expect(bare.title, 'FAKE DIRECT DEBIT');
      expect(bare.isDeclined, isTrue);
      expect(bare.isSettled, isFalse);
    });

    test('transactions request shape and pagination by last id', () async {
      for (int i = 0; i < 230; i++) {
        rig.fake.addTx(fakeTx('tx_${i.toString().padLeft(4, '0')}',
            DateTime.utc(2025, 1, 1).add(Duration(hours: i)), -100 - i,
            merchant: 'Fake Shop $i'));
      }
      final List<int> sizes = [];
      final int total = await rig.api.forEachTransactionPage(fakeAccountId,
          since: DateTime.utc(2024, 12, 31, 23, 59, 59, 500),
          onPage: (page) async => sizes.add(page.length));
      expect(total, 230);
      expect(sizes, [100, 100, 30]);
      final reqs = rig.fake.requestsTo('/transactions');
      final q0 = reqs[0].url.queryParametersAll;
      expect(q0['account_id'], [fakeAccountId]);
      expect(q0['limit'], ['100']);
      expect(q0['expand[]'], ['merchant']);
      expect(q0['since'], ['2024-12-31T23:59:59Z']);
      expect(q0['before'], ['2025-01-30T23:59:59Z']);
      expect(reqs[1].url.queryParameters['since'], 'tx_0099');
      expect(reqs[1].url.queryParameters['before'], '2025-01-30T23:59:59Z');
      expect(reqs[2].url.queryParameters['since'], 'tx_0199');
      // Then one request per later 30-day window, the last one open-ended.
      // A second before the last one ended, so an edge can't be missed.
      expect(reqs[3].url.queryParameters['since'], '2025-01-30T23:59:58Z');
      expect(reqs.last.url.queryParameters.containsKey('before'), isFalse);
    });

    test('years of history are fetched in windows Monzo accepts', () async {
      // Fake "now" is 2026-12-10. Three-plus years of weekly spending.
      final DateTime start = DateTime.utc(2023, 6, 1);
      int n = 0;
      for (DateTime t = start;
          t.isBefore(rig.fake.now);
          t = t.add(const Duration(days: 7))) {
        rig.fake.addTx(fakeTx('tx_${(n++).toString().padLeft(4, '0')}', t, -250,
            merchant: 'Fake Cafe'));
      }
      final List<String> ids = [];
      final int total = await rig.api.forEachTransactionPage(fakeAccountId,
          since: start,
          onPage: (page) async => ids.addAll(page.map((t) => t.id)));
      expect(total, n);
      expect(ids.toSet(), hasLength(n), reason: 'no duplicates');
      expect(ids, [...ids]..sort(), reason: 'oldest first');
      final reqs = rig.fake.requestsTo('/transactions');
      for (final r in reqs) {
        final p = r.url.queryParameters;
        final DateTime from = DateTime.parse(p['since']!);
        final DateTime to =
            p['before'] == null ? rig.fake.now : DateTime.parse(p['before']!);
        expect(to.difference(from).inDays, lessThanOrEqualTo(31));
      }
    });

    test('null since starts from 2015, not an unbounded request', () async {
      rig.fake.addTx(fakeTx('tx_a', DateTime.utc(2016, 3, 1), -100));
      rig.fake.addTx(fakeTx('tx_b', DateTime.utc(2026, 12, 1), -100));
      final List<String> ids = [];
      await rig.api.forEachTransactionPage(fakeAccountId,
          onPage: (page) async => ids.addAll(page.map((t) => t.id)));
      expect(ids, ['tx_a', 'tx_b']);
      final first = rig.fake.requestsTo('/transactions').first;
      expect(first.url.queryParameters['since'], '2015-01-01T00:00:00Z');
      expect(first.url.queryParameters['before'], isNotNull);
    });

    test('single transaction with merchant expand', () async {
      rig.fake.addTx(fakeTx('tx_one', DateTime.utc(2026, 3, 1), -999,
          merchant: 'Fake Cinema', category: 'entertainment'));
      final MonzoTransaction t = await rig.api.getTransaction('tx_one');
      expect(t.title, 'Fake Cinema');
      final req = rig.fake.requestsTo('/transactions/tx_one').single;
      expect(req.url.queryParametersAll['expand[]'], ['merchant']);
    });
  });

  group('approval polling', () {
    test('polls whoami until approved, then imports full history', () async {
      await rig.fake.connect(rig.secrets);
      rig.fake.approved = false;
      rig.fake.approveAfterWhoamiCalls = 4;
      rig.fake.addTx(fakeTx('tx_old', DateTime.utc(2023, 2, 1), -500,
          merchant: 'Fake Old Shop'));
      rig.fake.addTx(fakeTx('tx_new', DateTime.utc(2026, 12, 9), -700,
          merchant: 'Fake New Shop'));
      final service = rig.service();
      expect(await service.waitForApprovalAndImport(), isTrue);
      expect(rig.fake.whoamiCalls, 4);
      final MonzoSyncState state = await MonzoSyncState.load(rig.store);
      expect(state.approvedAt, isNotNull);
      expect(state.fullHistoryDone, isTrue);
      expect(state.fullHistoryPartial, isFalse);
      expect(rig.ledger.transactions, hasLength(2));
      expect(service.status.value.phase, MonzoPhase.connected);
    });

    test('gives up after the timeout', () async {
      await rig.fake.connect(rig.secrets);
      rig.fake.approved = false;
      rig.fake.whoamiClockStep = const Duration(minutes: 1);
      final service = rig.service(approvalTimeout: const Duration(minutes: 5));
      expect(await service.waitForApprovalAndImport(), isFalse);
      expect(rig.fake.whoamiCalls, inInclusiveRange(5, 7));
      expect(rig.ledger.transactions, isEmpty);
      expect(service.status.value.phase, MonzoPhase.waitingForApproval);
    });
  });
}
