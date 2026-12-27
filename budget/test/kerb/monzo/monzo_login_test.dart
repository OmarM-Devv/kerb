// The Monzo login must survive bad timing: Kerb closed mid-refresh, dropped
// or stalled connections, requests side by side, and disconnecting halfway.

import 'dart:async';
import 'dart:convert';

import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'fake_monzo.dart';

class _Killed implements Exception {}

/// Dies on the [killAt]-th write, as if iOS closed the app there.
class _MortalSecrets extends InMemorySecretStore {
  int writes = 0;
  int? killAt;
  @override
  Future<void> write(String key, String? value) async {
    if (killAt != null && ++writes >= killAt!) throw _Killed();
    await super.write(key, value);
  }
}

/// Lets [on] answer, delay or fail a request before Monzo sees it.
class _Hook extends http.BaseClient {
  _Hook(this.inner, this.on);
  final http.Client inner;
  final Future<http.StreamedResponse>? Function(
      http.BaseRequest r, Future<http.StreamedResponse> Function() send) on;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) =>
      on(r, () => inner.send(r)) ?? inner.send(r);
}

void main() {
  late MonzoTestRig rig;
  setUp(() => rig = MonzoTestRig());

  MonzoApiClient client(http.Client http, {SecretStore? secrets}) =>
      MonzoApiClient(
        httpClient: http,
        secrets: secrets ?? rig.secrets,
        now: () => rig.fake.now,
        requestTimeout: const Duration(milliseconds: 60),
        tokenTimeout: const Duration(seconds: 2),
        retryDelays: const [Duration.zero, Duration.zero],
      );

  test('Kerb closed at any point while saving a renewed login: still logged in',
      () async {
    for (int at = 2; at <= 4; at++) {
      final MonzoTestRig rig = MonzoTestRig();
      final _MortalSecrets secrets = _MortalSecrets();
      await rig.fake.connect(secrets, validFor: Duration.zero);
      secrets.killAt = at;
      final MonzoApiClient api = MonzoApiClient(
          httpClient: rig.fake.client, secrets: secrets,
          now: () => rig.fake.now);
      await expectLater(api.listAccounts(), throwsA(isA<_Killed>()));
      secrets.killAt = null;
      final MonzoApiClient reopened = MonzoApiClient(
          httpClient: rig.fake.client, secrets: secrets,
          now: () => rig.fake.now);
      expect(await reopened.listAccounts(), isNotEmpty, reason: 'write $at');
    }
  });

  test('two requests refused together renew the login once, and both work',
      () async {
    await rig.fake.connect(rig.secrets);
    rig.fake.revokeAccessToken();
    // The balance is refused only after the other request has renewed.
    final Completer<void> renewed = Completer<void>();
    int balances = 0;
    final MonzoApiClient api = client(_Hook(rig.fake.client, (r, send) {
      if (r.url.path == '/balance' && balances++ == 0) {
        return send().then((res) async {
          await renewed.future;
          return res;
        });
      }
      return null;
    }));
    final Future<Object> balance = api.getBalance(fakeAccountId);
    await api.listAccounts();
    renewed.complete();
    await balance;
    expect(rig.fake.requestsTo('/oauth2/token'), hasLength(1));
  });

  test('a dropped connection or a busy Monzo is tried again', () async {
    await rig.fake.connect(rig.secrets, validFor: Duration.zero);
    final Map<String, int> seen = {};
    final MonzoApiClient api = client(_Hook(rig.fake.client, (r, send) {
      final int n = seen.update(r.url.path, (n) => n + 1, ifAbsent: () => 1);
      if (n == 1) throw http.ClientException('dropped', r.url);
      if (n == 2) {
        return Future.value(http.StreamedResponse(const Stream.empty(), 503));
      }
      return null;
    }));
    expect(await api.listAccounts(), isNotEmpty);
    expect(seen, {'/oauth2/token': 3, '/accounts': 3});
  });

  test('a stalled connection gives up, and the next sync works', () async {
    await rig.fake.connect(rig.secrets);
    bool stalled = true;
    final MonzoApiClient api = client(_Hook(rig.fake.client,
        (r, send) => stalled ? Completer<http.StreamedResponse>().future : null));
    await expectLater(api.listAccounts(), throwsA(isA<MonzoUnreachable>()));
    stalled = false;
    expect(await api.listAccounts(), isNotEmpty);
  });

  test('a renewed login that arrives late is still saved', () async {
    await rig.fake.connect(rig.secrets, validFor: Duration.zero);
    final MonzoApiClient api = client(_Hook(rig.fake.client, (r, send) =>
        r.method == 'POST'
            ? send().then((res) async {
                await Future<void>.delayed(const Duration(milliseconds: 150));
                return res;
              })
            : null));
    await expectLater(api.listAccounts(), throwsA(isA<MonzoUnreachable>()));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await rig.secrets.read(MonzoSecretKeys.refreshToken),
        rig.fake.validRefreshToken);
    expect(await api.listAccounts(), isNotEmpty);
  });

  test('disconnecting while the login is being renewed leaves no tokens',
      () async {
    await rig.fake.connect(rig.secrets, validFor: Duration.zero);
    late MonzoApiClient api;
    api = client(_Hook(rig.fake.client, (r, send) => r.method == 'POST'
        ? send().then((res) async {
            await api.forgetAll();
            return res;
          })
        : null));
    await expectLater(api.listAccounts(), throwsA(isA<MonzoAuthExpired>()));
    expect(rig.secrets.values, isEmpty);
  });

  test('the old login failing late does not wipe a new one', () async {
    await rig.fake.connect(rig.secrets, validFor: Duration.zero);
    rig.fake.refreshFails = true;
    final MonzoApiClient api = client(_Hook(rig.fake.client, (r, send) =>
        r.method == 'POST'
            ? send().then((res) async {
                await rig.fake.connect(rig.secrets); // logged in again
                return res;
              })
            : null));
    expect(await api.listAccounts(), isNotEmpty);
  });

  test('names are read as UTF-8 even when Monzo does not say so', () async {
    await rig.fake.connect(rig.secrets);
    final MonzoApiClient api = client(_Hook(rig.fake.client, (r, send) =>
        Future.value(http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'transaction': fakeTx('tx_1', DateTime.utc(2026), -100,
                  merchant: 'Café Fâke'),
            }))),
            200,
            headers: {'content-type': 'application/json'}))));
    expect((await api.getTransaction('tx_1')).title, 'Café Fâke');
  });

  test('a link without the right state is ignored, whatever it says', () async {
    await rig.api.saveClientCredentials(fakeClientId, fakeClientSecret);
    final MonzoService service = rig.service();
    await service.connect();
    final String state = rig.launched.single.queryParameters['state']!;
    for (final String link in [
      'kerb://monzo-auth?error=Call+0000+000+000',
      'kerb://monzo-auth?error=Call+0000+000+000&state=forged',
      'kerb://monzo-auth?code=forged&state=forged',
    ]) {
      expect(await service.handleRedirect(Uri.parse(link)), isFalse);
      expect(service.status.value.message, isNot(contains('0000')));
      expect(service.status.value.phase, MonzoPhase.waitingForLogin);
    }
    expect(rig.fake.requests, isEmpty);
    // The real one still works.
    expect(
        await service.handleRedirect(Uri.parse(
            'kerb://monzo-auth?code=fake-auth-code&state=$state')),
        isTrue);
    await service.disconnect();
  });
}
