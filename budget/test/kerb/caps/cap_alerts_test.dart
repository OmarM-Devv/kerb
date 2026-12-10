import 'package:budget/kerb/caps/cap_alerts.dart';
import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeNotifier implements CapAlertNotifier {
  final List<String> titles = [];
  @override
  Future<void> show(CapAlert alert, String title, String body) async =>
      titles.add(title);
}

void main() {
  late InMemoryKerbStore store;
  late InMemoryKerbData data;
  late FakeNotifier notifier;
  late DateTime now;
  late CapAlertService service;

  setUp(() async {
    store = InMemoryKerbStore();
    data = InMemoryKerbData(categories: const [
      CategoryInfo(pk: "dining", name: "Eating out"),
    ]);
    notifier = FakeNotifier();
    now = DateTime(2025, 12, 10, 12);
    service = CapAlertService(
      store: store,
      txns: data,
      categories: data,
      notifier: notifier,
      clock: () => now,
    );
    await CapsStore(store).setCap(const CategoryCap(
        categoryPk: "dining", limit: 50, period: CapPeriod.weekly));
  });

  KerbTxn spend(String id, double amount, DateTime date) =>
      KerbTxn(id: id, amount: amount, date: date, categoryPk: "dining");

  test('sends each alert once, persisted across service instances', () async {
    data.add(spend("a", -42, DateTime(2025, 12, 9)));
    expect((await service.check()).map((a) => a.threshold), [80]);
    expect(notifier.titles, ["Eating out: 84% of cap used"]);

    // A fresh service (e.g. after the app restarts) remembers what was sent.
    final CapAlertService again = CapAlertService(
        store: store,
        txns: data,
        categories: data,
        notifier: notifier,
        clock: () => now);
    expect(await again.check(), isEmpty);

    data.add(spend("b", -10, DateTime(2025, 12, 10)));
    expect((await again.check()).map((a) => a.threshold), [100]);
    expect(notifier.titles.last, "Eating out cap reached");
    expect(await service.check(), isEmpty);
  });

  test('overlapping checks never double-send', () async {
    data.add(spend("a", -45, DateTime(2025, 12, 9)));
    final results = await Future.wait([service.check(), service.check()]);
    expect(results.expand((r) => r).length, 1);
    expect(notifier.titles.length, 1);
  });

  test('watching re-checks after a transaction is added', () async {
    service.startWatching(debounce: const Duration(milliseconds: 10));
    data.add(spend("a", -55, DateTime(2025, 12, 10)));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(notifier.titles, ["Eating out cap reached"]);
    await service.stopWatching();
  });

  test('no caps means no work', () async {
    await CapsStore(store).removeCap("dining");
    data.add(spend("a", -500, DateTime(2025, 12, 9)));
    expect(await service.check(), isEmpty);
    expect(notifier.titles, isEmpty);
  });
}
