// Approving again every 90 days, logging in while a sync runs, disconnecting
// during one, and what Kerb says when Monzo can't be reached.

import 'dart:async';

import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'fake_monzo.dart';

class _Hook extends http.BaseClient {
  _Hook(this.inner);
  final http.Client inner;
  Future<void> Function(http.BaseRequest r)? before;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) async {
    await before?.call(r);
    return inner.send(r);
  }
}

void main() {
  late MonzoTestRig rig;
  late _Hook hook;
  late MonzoService service;
  final List<Uri> launched = [];

  Future<MonzoSyncState> state() => MonzoSyncState.load(rig.store);

  setUp(() async {
    rig = MonzoTestRig();
    hook = _Hook(rig.fake.client);
    launched.clear();
    final MonzoApiClient api = MonzoApiClient(
        httpClient: hook,
        secrets: rig.secrets,
        now: () => rig.fake.now,
        retryDelays: const []);
    service = MonzoService(
        api: api,
        sync: MonzoSync(
            api: api, ledger: rig.ledger, store: rig.store,
            now: () => rig.fake.now),
        store: rig.store,
        launcher: (url) async {
          launched.add(url);
          return true;
        },
        now: () => rig.fake.now,
        pollInterval: const Duration(milliseconds: 1));
    await rig.fake.connect(rig.secrets);
    final MonzoSyncState s = await state();
    s.approvedAt = rig.fake.now.subtract(const Duration(minutes: 1));
    await s.save(rig.store);
    rig.fake
      ..addTx(fakeTx('tx_old', DateTime.utc(2023, 2), -500, merchant: 'Fake Old'))
      ..addTx(fakeTx('tx_1', rig.fake.now.subtract(const Duration(days: 1)),
          -700, merchant: 'Fake New'));
    await service.syncNow();
    expect((await state()).fullHistoryDone, isTrue);
    rig.fake.requests.clear();
  });

  Future<void> logIn({bool fullHistory = false}) async {
    await service.connect(fullHistory: fullHistory);
    final String s = launched.last.queryParameters['state']!;
    expect(
        await service.handleRedirect(
            Uri.parse('kerb://monzo-auth?code=fake-auth-code&state=$s')),
        isTrue);
  }

  Future<void> until(MonzoPhase phase) async {
    for (int i = 0; i < 500 && service.status.value.phase != phase; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(service.status.value.phase, phase);
  }

  DateTime firstAsked() => DateTime.parse(rig.fake
      .requestsTo('/transactions')
      .first
      .url
      .queryParameters['since']!);

  test('approving again only reads what is new; asking for everything does',
      () async {
    rig.fake.now = rig.fake.now.add(const Duration(days: 20));
    await logIn();
    await until(MonzoPhase.connected);
    expect(firstAsked().isAfter(DateTime.utc(2026, 12)), isTrue);
    expect((await state()).fullHistoryDone, isTrue);

    rig.fake.requests.clear();
    await logIn(fullHistory: true);
    await until(MonzoPhase.connected);
    expect(firstAsked().year, 2023);

    // Too long since the last sync for a normal one to reach back to it.
    rig.fake.now = rig.fake.now.add(const Duration(days: 100));
    rig.fake.requests.clear();
    await logIn();
    await until(MonzoPhase.connected);
    expect(firstAsked().year, 2023);
  });

  test('logging in for the full history while a sync is running still gets it',
      () async {
    rig.fake.now = rig.fake.now.add(const Duration(hours: 1));
    final Completer<void> hold = Completer<void>();
    hook.before = (r) async {
      if (r.url.path == '/transactions') await hold.future;
    };
    final Future<void> running = service.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    unawaited(Future<void>.delayed(const Duration(milliseconds: 20), () {
      hook.before = null;
      hold.complete();
    }));
    await logIn(fullHistory: true);
    await running;
    bool asked() => rig.fake
        .requestsTo('/transactions')
        .any((r) => r.url.queryParameters['since']!.startsWith('2023'));
    for (int i = 0; i < 500 && !asked(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(asked(), isTrue);
    await until(MonzoPhase.connected);
    expect((await state()).lastError, isNull);
  });

  test('disconnecting during a sync stays disconnected', () async {
    rig.fake.now = rig.fake.now.add(const Duration(hours: 1));
    final Completer<void> hold = Completer<void>();
    hook.before = (r) async {
      if (r.url.path == '/transactions') await hold.future;
    };
    final Future<void> running = service.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await service.disconnect();
    hold.complete();
    await running;
    final MonzoSyncState s = await state();
    expect((s.approvedAt, s.accountLabel, s.lastError), (null, null, null));
    expect(rig.secrets.values, isEmpty);
    expect(service.status.value.message, startsWith('Disconnected'));
  });

  test('iOS handing over the login link twice does no harm', () async {
    rig.fake.approved = false;
    await service.connect();
    final Uri link = Uri.parse('kerb://monzo-auth?code=fake-auth-code'
        '&state=${launched.last.queryParameters['state']}');
    await Future.wait(
        [service.handleRedirect(link), service.handleRedirect(link)]);
    await service.handleRedirect(link);
    expect(rig.fake.requestsTo('/oauth2/token'), hasLength(1));
    await until(MonzoPhase.waitingForApproval);
    expect(service.status.value.message, startsWith('Approve Kerb'));
    await service.disconnect();
  });

  test('disconnecting, then logging in as someone else, reads it all',
      () async {
    await service.disconnect();
    await rig.api.saveClientCredentials(fakeClientId, fakeClientSecret);
    await logIn();
    await until(MonzoPhase.connected);
    expect(firstAsked().year, 2023);
  });

  test('"Sync now" while waiting for approval does not call it a dead login',
      () async {
    rig.fake.approved = false;
    await logIn();
    await until(MonzoPhase.waitingForApproval);
    await service.syncNow();
    expect((await state()).lastError, isNull);
    rig.fake.approved = true;
    await until(MonzoPhase.connected);
  });

  test('approved again in the Monzo app: sync resumes without a new login',
      () async {
    rig.fake
      ..approved = false
      ..now = rig.fake.now.add(const Duration(hours: 1));
    await service.syncNow();
    expect(service.status.value.phase, MonzoPhase.needsReconnect);
    await service.syncIfDue();
    expect(service.status.value.phase, MonzoPhase.needsReconnect);
    rig.fake.approved = true;
    await service.syncIfDue();
    expect(service.status.value.phase, MonzoPhase.connected);
    expect(service.status.value.lastSyncAt, rig.fake.now);
  });

  test('offline: says so plainly, and the next open tries again', () async {
    rig.fake.now = rig.fake.now.add(const Duration(hours: 1));
    hook.before = (r) => throw http.ClientException('offline', r.url);
    await service.syncIfDue();
    expect(service.status.value.phase, MonzoPhase.connected);
    expect(service.status.value.message, contains('internet connection'));
    expect(service.status.value.message, isNot(contains('acc_')));
    hook.before = null;
    await service.syncIfDue();
    expect(service.status.value.lastSyncAt, rig.fake.now);
  });

  test('a rejected client ID or secret says what to check', () async {
    await rig.secrets.write(MonzoSecretKeys.clientSecret, 'wrong');
    await service.connect();
    final String s = launched.last.queryParameters['state']!;
    await service.handleRedirect(
        Uri.parse('kerb://monzo-auth?code=fake-auth-code&state=$s'));
    expect(service.status.value.message,
        allOf(contains('client ID'), contains('redirect URL')));
  });

  test('the balance does not wait for the transactions', () async {
    rig.fake.now = rig.fake.now.add(const Duration(hours: 1));
    await service.syncNow();
    final List<String> paths =
        rig.fake.requests.map((r) => r.url.path).toList();
    expect(paths.indexOf('/balance'), lessThan(paths.indexOf('/transactions')));
    expect(paths.where((p) => p == '/balance'), hasLength(1));
    expect(service.status.value.balance!.balancePence, 12345);
  });
}
