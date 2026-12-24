import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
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

  /// Set to fail the next saves, as a locked database would.
  bool broken = false;

  @override
  Future<String> walletPk({String? otherCard}) async =>
      otherCard == null ? 'monzo-wallet' : 'account for $otherCard';

  @override
  Future<String?> insert({
    required String title,
    required double amount,
    required String note,
    required String categoryPk,
    required String walletPk,
    required DateTime date,
  }) async {
    if (broken) throw StateError('database is locked');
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

  test('a tap with no merchant matches the Monzo payment', () async {
    backend.existing.add(DedupeEntry(
        id: 'm1',
        amount: -3.20,
        time: now.subtract(const Duration(seconds: 5)),
        merchant: 'Costa',
        source: KerbTxnOrigin.monzo));
    final results = await logger.logQueue([
      {'merchant': 'Unknown merchant', 'amount': '£3.20'},
      {'merchant': '', 'amount': '£3.20'},
    ]);
    expect(results.map((r) => r.status),
        everyElement(ApplePayLogStatus.alreadyFromMonzo));
    expect(await SyncReview.load(store), isEmpty);
  });

  test('no merchant and hours apart: counted once, but flagged', () async {
    backend.existing.add(DedupeEntry(
        id: 'm1',
        amount: -3.20,
        time: now.subtract(const Duration(hours: 9)),
        merchant: 'Costa',
        source: KerbTxnOrigin.monzo));
    final r = await logger.log(ev('', -3.20, now));
    expect(r.status, ApplePayLogStatus.alreadyFromMonzo);
    expect((await SyncReview.load(store)).single.text, contains('Costa'));
  });

  test('an amount in another currency is never logged as pounds', () async {
    final results = await logger.logQueue([
      {'merchant': 'Bar', 'amount': '€12.50', 'card': 'Monzo'},
      {'merchant': 'Bar', 'amount': r'US$5.00', 'card': 'Example Bank'},
    ]);
    expect(results.map((r) => r.status),
        everyElement(ApplePayLogStatus.foreignCurrency));
    expect(backend.inserted, isEmpty);
    // Monzo sync adds the first; nothing will add the second.
    expect((await SyncReview.load(store)).single.text,
        allOf(contains(r'US$5.00'), contains('Example Bank')));
  });

  test("another bank's card is logged to its own account", () async {
    backend.existing.add(DedupeEntry(
        id: 'm1',
        amount: -3.40,
        time: now.subtract(const Duration(hours: 1)),
        merchant: 'Costa',
        source: KerbTxnOrigin.monzo));
    final r = await logger.log(ApplePayEvent(
        merchant: 'Costa', amount: -3.40, card: 'Example Bank Debit',
        time: now, source: ApplePaySource.appIntent));
    expect(r.status, ApplePayLogStatus.logged);
    expect(backend.inserted.values.single['walletPk'],
        'account for Example Bank Debit');
  });

  test('walletForCard', () {
    const monzo = (pk: 'm', name: 'Monzo');
    const bank = (pk: 'b', name: 'Bank');
    const example = (pk: 'e', name: 'Example');
    expect(walletForCard(null, [bank, monzo], 'b'), 'm');
    expect(walletForCard(null, [bank], 'b'), 'b');
    expect(walletForCard('Example Debit', [bank, example, monzo], 'b'), 'e');
    expect(walletForCard('Other Visa', [example, bank, monzo], 'b'), 'b');
    expect(walletForCard('Other Visa', [monzo, bank], 'm'), 'b');
    expect(walletForCard('Other Visa', [monzo], 'm'), isNull);
  });

  group('Apple Pay queue', () {
    const channel = MethodChannel('test/applepay');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('returns queued items', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pending');
        return [
          {'merchant': 'Pret', 'amount': '£2.10', 'card': 'Monzo'},
        ];
      });
      final items = await pendingApplePay(channel: channel);
      expect(items.single['merchant'], 'Pret');
      final results = await logger.logQueue(items);
      expect(results.single.status, ApplePayLogStatus.logged);
    });

    test('a payment leaves the queue only once it is saved', () async {
      final List<Map<dynamic, dynamic>> queue = [
        {'merchant': 'Pret', 'amount': '£2.10', 'timestamp': '2026-12-10T10:00:00Z'},
        {'merchant': 'Costa', 'amount': '£3.20', 'timestamp': '2026-12-10T11:00:00Z'},
      ];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'pending') return queue;
        expect(call.method, 'clearPending');
        queue.removeWhere((q) => q['merchant'] == call.arguments['merchant']);
        return null;
      });
      Future<void> drain() async => logger.logQueue(
          await pendingApplePay(channel: channel),
          onDone: (item) => clearPendingApplePay(item, channel: channel));

      backend.broken = true;
      await drain();
      expect(queue, hasLength(2));
      expect(backend.inserted, isEmpty);

      backend.broken = false;
      // Saved, but Kerb was closed before the queue was cleared.
      await logger.logQueue(await pendingApplePay(channel: channel));
      await drain();
      expect(queue, isEmpty);
      expect(backend.inserted, hasLength(2));
    });

    test('missing native side means nothing queued', () async {
      expect(await pendingApplePay(channel: channel), isEmpty);
    });

    test('platform error means nothing queued', () async {
      messenger.setMockMethodCallHandler(
          channel, (call) async => throw PlatformException(code: 'x'));
      expect(await pendingApplePay(channel: channel), isEmpty);
    });
  });
}
