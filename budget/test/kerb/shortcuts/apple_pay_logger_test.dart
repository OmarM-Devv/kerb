import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/shortcuts/apple_pay_channel.dart';
import 'package:budget/kerb/shortcuts/apple_pay_event.dart';
import 'package:budget/kerb/shortcuts/apple_pay_logger.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeBackend implements ApplePayBackend {
  final List<DedupeEntry> existing = [];
  final Map<String, Map<String, dynamic>> inserted = {};
  List<CategoryInfo> categories = const [
    CategoryInfo(pk: '1', name: 'Dining'),
    CategoryInfo(pk: '3', name: 'Shopping'),
  ];
  int _n = 0;

  @override
  Future<List<DedupeEntry>> autoLoggedNear(DateTime time, Duration window) async =>
      existing
          .where((e) => e.time.difference(time).abs() <= window)
          .toList();

  @override
  Future<List<CategoryInfo>> expenseCategories() async => categories;

  @override
  Future<String> walletPk() async => 'monzo-wallet';

  @override
  Future<String?> insert({
    required String title,
    required double amount,
    required String note,
    required String categoryPk,
    required String walletPk,
    required DateTime date,
  }) async {
    final String pk = 'tx${_n++}';
    inserted[pk] = {
      'title': title,
      'amount': amount,
      'categoryPk': categoryPk,
      'walletPk': walletPk,
    };
    existing.add(DedupeEntry(
        id: pk,
        amount: amount,
        time: date,
        merchant: title,
        source: KerbTxnOrigin.applePay));
    return pk;
  }

  @override
  Future<void> delete(String transactionPk) async {
    inserted.remove(transactionPk);
    existing.removeWhere((e) => e.id == transactionPk);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final DateTime now = DateTime(2026, 12, 10, 12);
  late FakeBackend backend;
  late InMemoryKerbStore store;
  late ApplePayLogger logger;
  late List<String> shown;

  setUp(() {
    backend = FakeBackend();
    store = InMemoryKerbStore();
    shown = [];
    logger = ApplePayLogger(
      backend: backend,
      txns: InMemoryKerbData(),
      store: store,
      categoriser: MerchantCategoriser(store),
      feedback: (t, d) => shown.add(t),
      clock: () => now,
    );
  });

  ApplePayEvent ev(String m, double a, DateTime t) => ApplePayEvent(
      merchant: m, amount: a, card: 'Monzo', time: t, source: ApplePaySource.url);

  test('logs instantly with the default expense category and Monzo wallet',
      () async {
    final r = await logger.log(ev('Costa', -3.40, now));
    expect(r.status, ApplePayLogStatus.logged);
    expect(backend.inserted.values.single['categoryPk'], '3');
    expect(backend.inserted.values.single['walletPk'], 'monzo-wallet');
    expect(shown.single, contains('Logged £3.40 at Costa'));
  });

  test('uses a learned category for the merchant', () async {
    await MerchantCategoriser(store).learn('Costa', '1');
    final r = await logger.log(ev('COSTA', -3.40, now));
    expect(r.categoryPk, '1');
  });

  test('a repeated delivery within 2 minutes is logged once', () async {
    await logger.log(ev('Costa', -3.40, now));
    final r = await logger
        .log(ev('Costa', -3.40, now.add(const Duration(seconds: 50))));
    expect(r.status, ApplePayLogStatus.duplicateDelivery);
    expect(backend.inserted, hasLength(1));
  });

  test('two genuine purchases 10 minutes apart are both logged', () async {
    await logger.log(ev('Costa', -3.40, now));
    final r = await logger
        .log(ev('Costa', -3.40, now.add(const Duration(minutes: 10))));
    expect(r.status, ApplePayLogStatus.logged);
    expect(backend.inserted, hasLength(2));
  });

  test('skips a payment Monzo sync already imported', () async {
    backend.existing.add(DedupeEntry(
        id: 'm1',
        amount: -3.40,
        time: now.subtract(const Duration(hours: 1)),
        merchant: 'COSTA COFFEE #12',
        source: KerbTxnOrigin.monzo));
    final r = await logger.log(ev('Costa', -3.40, now));
    expect(r.status, ApplePayLogStatus.alreadyFromMonzo);
    expect(r.matchedId, 'm1');
    expect(backend.inserted, isEmpty);
  });

  test('unreadable amount is not logged and tells the user', () async {
    final r = await logger.logParsed(
        applePayEventFromUri(Uri.parse('kerb://applepay?amount=lots'), now));
    expect(r.status, ApplePayLogStatus.invalid);
    expect(backend.inserted, isEmpty);
    expect(shown.single, 'Apple Pay payment not logged');
  });

  test('no expense categories means nothing is logged', () async {
    backend.categories = const [];
    final r = await logger.log(ev('Costa', -3.40, now));
    expect(r.status, ApplePayLogStatus.noCategory);
  });

  test('"Test it" logs a penny and removes it again', () async {
    final r = await logger.runTest();
    expect(r.status, ApplePayLogStatus.logged);
    expect(backend.inserted, isEmpty);
  });

  group('drainPendingApplePay', () {
    const channel = MethodChannel('test/applepay');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('returns queued items', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'drainPending');
        return [
          {'merchant': 'Pret', 'amount': '£2.10', 'card': 'Monzo'},
        ];
      });
      final items = await drainPendingApplePay(channel: channel);
      expect(items.single['merchant'], 'Pret');
      final results = await logger.logQueue(items);
      expect(results.single.status, ApplePayLogStatus.logged);
    });

    test('missing native side means nothing queued', () async {
      expect(await drainPendingApplePay(channel: channel), isEmpty);
    });

    test('platform error means nothing queued', () async {
      messenger.setMockMethodCallHandler(
          channel, (call) async => throw PlatformException(code: 'x'));
      expect(await drainPendingApplePay(channel: channel), isEmpty);
    });
  });
}
