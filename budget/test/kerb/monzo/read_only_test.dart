// Kerb's Monzo integration must only READ from Monzo. This test fails if any
// code path can make a non-GET request to Monzo, other than the single OAuth
// token call (POST https://api.monzo.com/oauth2/token), which is marked with
// "kerb-monzo-allowed-post".

import 'dart:io';

import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_monzo.dart';

const String marker = 'kerb-monzo-allowed-post';

List<File> monzoRelatedSources() {
  final Directory lib = Directory('lib');
  expect(lib.existsSync(), isTrue,
      reason: 'run flutter test from the budget/ directory');
  return lib
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where((f) {
    final String path = f.path.replaceAll('\\', '/');
    if (path.contains('lib/kerb/monzo/')) return true;
    return f.readAsStringSync().contains('monzo.com');
  }).toList();
}

void main() {
  group('static scan', () {
    late List<File> files;
    setUpAll(() => files = monzoRelatedSources());

    test('finds the Monzo sources', () {
      final Iterable<String> names =
          files.map((f) => f.path.replaceAll('\\', '/'));
      expect(names, contains(endsWith('lib/kerb/monzo/monzo_api.dart')));
      expect(names, contains(endsWith('lib/kerb/monzo/monzo_sync.dart')));
    });

    test('no write HTTP methods except the marked token call', () {
      final RegExp writeCall = RegExp(r'\.(post|put|patch|delete|head)\s*\(');
      final RegExp writeRequest = RegExp(
          r'''(Request|MultipartRequest|StreamedRequest)\s*\(\s*['"](POST|PUT|PATCH|DELETE)['"]''',
          caseSensitive: false);
      final RegExp methodString = RegExp(
          r'''method\s*[:=]\s*['"](POST|PUT|PATCH|DELETE)['"]''',
          caseSensitive: false);
      int allowed = 0;
      final List<String> violations = [];
      for (final File f in files) {
        final List<String> lines = f.readAsLinesSync();
        for (int i = 0; i < lines.length; i++) {
          final String line = lines[i];
          final bool hit = writeCall.hasMatch(line) ||
              writeRequest.hasMatch(line) ||
              methodString.hasMatch(line);
          if (!hit) continue;
          if (line.contains(marker) && line.contains('.post(')) {
            allowed++;
          } else {
            violations.add('${f.path}:${i + 1}: ${line.trim()}');
          }
        }
      }
      expect(violations, isEmpty,
          reason: 'Monzo code must be read-only (GET only)');
      expect(allowed, 1,
          reason: 'exactly one marked POST (the OAuth token call) may exist');
      final int markers = files
          .map((f) => marker.allMatches(f.readAsStringSync()).length)
          .fold(0, (a, b) => a + b);
      expect(markers, 1);
    });

    test('the marked POST targets the token endpoint', () {
      final File api = files.firstWhere(
          (f) => f.path.replaceAll('\\', '/').endsWith('monzo/monzo_api.dart'));
      final String line =
          api.readAsLinesSync().firstWhere((l) => l.contains(marker));
      expect(line, contains('Uri.parse(tokenUrl)'));
      expect(api.readAsStringSync(),
          contains('"https://api.monzo.com/oauth2/token"'));
    });

    test('data requests go through one GET call site', () {
      final File api = files.firstWhere(
          (f) => f.path.replaceAll('\\', '/').endsWith('monzo/monzo_api.dart'));
      final String src = api.readAsStringSync();
      // _get issues the GET (and its single retry after a refresh).
      expect(RegExp(r'_http\.get\(').allMatches(src).length, 2);
      expect(RegExp(r'_http\.(send|read|readBytes)\(').hasMatch(src), isFalse);
      // No other http clients are used anywhere in the Monzo code.
      for (final File f in files) {
        final String s = f.readAsStringSync();
        expect(RegExp(r'\b(HttpClient|Dio)\s*\(').hasMatch(s), isFalse,
            reason: f.path);
      }
    });

    test('no write endpoints referenced', () {
      final RegExp writePath = RegExp(
          r'''['"][^'"\n]*/(feed|webhooks|attachment|attachments|deposit|withdraw|logout|transaction-receipts|annotations)\b''');
      for (final File f in files) {
        expect(writePath.hasMatch(f.readAsStringSync()), isFalse,
            reason: '${f.path} references a Monzo write endpoint');
      }
    });
  });

  test('runtime: a full connect + sync only uses GET (plus the token POST)',
      () async {
    final MonzoTestRig rig = MonzoTestRig();
    final DateTime now = rig.fake.now;
    for (int i = 0; i < 120; i++) {
      rig.fake.addTx(fakeTx('tx_${i.toString().padLeft(4, '0')}',
          now.subtract(Duration(days: 400 - i * 3)), -(50 + i),
          merchant: 'Fake Merchant $i', category: 'groceries'));
    }
    rig.fake.addTx(fakeTx('tx_pot', now.subtract(const Duration(days: 1)), -1000,
        metadata: {'pot_id': 'pot_FAKE1'}, scheme: 'uk_retail_pot'));
    rig.fake.addTx(fakeTx('tx_pending', now.subtract(const Duration(days: 20)),
        -1234, merchant: 'Fake Pending', settled: false));

    final MonzoService service = rig.service();
    await service.saveCredentials(fakeClientId, fakeClientSecret);
    expect(await service.connect(), isTrue);
    final Uri auth = rig.launched.single;
    expect(auth.host, 'auth.monzo.com');

    rig.fake.approved = false;
    rig.fake.approveAfterWhoamiCalls = 3;
    expect(
        await service.handleRedirect(Uri.parse(
            'kerb://monzo-auth?code=fake-auth-code&state=${auth.queryParameters['state']}')),
        isTrue);
    // Approval polling + full import run in the background.
    for (int i = 0;
        i < 500 && service.status.value.phase != MonzoPhase.connected;
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(service.status.value.phase, MonzoPhase.connected);
    await service.syncNow();
    expect(rig.ledger.transactions, hasLength(121));

    // Expired token -> refresh; then incremental sync, balance, pots.
    rig.fake.now = now.add(const Duration(hours: 7));
    await service.syncNow();
    rig.fake.revokeAccessToken();
    await service.loadBalance();
    await service.pots();
    await rig.api.getTransaction('tx_0001');
    await service.disconnect();

    final List<String> calls = rig.fake.requests
        .map((r) => '${r.method} ${r.url.scheme}://${r.url.host}${r.url.path}')
        .toList();
    expect(calls.where((c) => c.startsWith('GET ')), isNotEmpty);
    expect(calls.where((c) => c.startsWith('POST ')).length,
        greaterThanOrEqualTo(3)); // code exchange + 2 refreshes
    for (final String c in calls) {
      expect(
          c.startsWith('GET https://api.monzo.com/') ||
              c == 'POST https://api.monzo.com/oauth2/token',
          isTrue,
          reason: 'unexpected Monzo request: $c');
    }
    // The endpoints exercised are exactly the allowed read endpoints.
    final Set<String> paths = rig.fake.requests
        .where((r) => r.method == 'GET')
        .map((r) => r.url.path.startsWith('/transactions/')
            ? '/transactions/{id}'
            : r.url.path)
        .toSet();
    expect(
        paths,
        containsAll(<String>[
          '/ping/whoami',
          '/accounts',
          '/balance',
          '/transactions',
          '/transactions/{id}',
          '/pots',
        ]));
    expect(
        paths.difference({
          '/ping/whoami',
          '/accounts',
          '/balance',
          '/transactions',
          '/transactions/{id}',
          '/pots',
        }),
        isEmpty);
  });
}
