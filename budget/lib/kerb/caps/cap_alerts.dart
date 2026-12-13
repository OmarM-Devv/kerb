// Kerb: checks category caps and sends 80% / 100% alerts, at most once per
// threshold per category per period (recorded in KerbStore).
//
// Runs on app open/resume (kerb_startup section 3), after every Apple Pay
// log, and whenever the transactions table changes while the app is running
// (a cheap drift table-update stream, debounced; the query only runs then).
//
// Depends only on interfaces, so it is tested with in-memory fakes. The app
// wiring (database + local notifications) is in cap_alerts_app.dart.

import 'dart:async';

import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:flutter/foundation.dart';

abstract class CapAlertNotifier {
  Future<void> show(CapAlert alert, String title, String body);
}

class CapAlertService {
  CapAlertService({
    KerbStore? store,
    required this.txns,
    required this.categories,
    required this.notifier,
    DateTime Function()? clock,
  })  : _store = store,
        _clock = clock ?? DateTime.now;

  final KerbStore? _store;
  final KerbTxnSource txns;
  final KerbCategorySource categories;
  final CapAlertNotifier notifier;
  final DateTime Function() _clock;

  Future<List<CapAlert>> _last = Future.value(const []);
  StreamSubscription<void>? _watch;
  Timer? _debounce;

  bool get isWatching => _watch != null;

  /// Checks every cap now and sends any due alerts. Calls are serialised so
  /// overlapping triggers never send the same alert twice.
  Future<List<CapAlert>> check() {
    final Future<List<CapAlert>> run =
        _last.catchError((_) => const <CapAlert>[]).then((_) => _check());
    _last = run;
    return run;
  }

  Future<List<CapAlert>> _check() async {
    final CapsStore capsStore = CapsStore(_store);
    final List<CategoryCap> caps = await capsStore.loadCaps();
    if (caps.isEmpty) return const [];
    final PaydaySettings? payday = await PaydayStore(_store).load();
    final DateTime now = _clock();
    final List<KerbTxn> list =
        await txns.getRange(coveringRange(caps, now, payday: payday));
    final List<CapStatus> statuses =
        computeCapStatuses(caps, list, now, payday: payday);
    final CapAlertLedger ledger = await capsStore.loadLedger();
    final List<CapAlert> alerts = evaluateCapAlerts(statuses, ledger);
    if (alerts.isEmpty) return alerts;
    // Record before notifying, so a crash can never cause a repeat alert.
    await capsStore.saveLedger(ledger);
    final Map<String, String> names = {
      for (final CategoryInfo c in await categories.getExpenseCategories())
        c.pk: c.name
    };
    for (final CapAlert alert in alerts) {
      final text = capAlertText(
          alert, names[alert.categoryPk] ?? "Category", formatGbpCompact);
      try {
        await notifier.show(alert, text.title, text.body);
      } catch (e) {
        debugPrint("Kerb caps: notification failed: ${e.runtimeType}");
      }
    }
    debugPrint("Kerb caps: sent ${alerts.length} alert(s)");
    return alerts;
  }

  /// The food bucket spans multiple categories and has its own week start.
  /// Keep a separate ledger so category edits cannot reset these alerts.
  Future<void> checkFood(CapStatus status) async {
    final store = _store ?? KerbStore.instance;
    const key = 'food.alerts';
    final ledger = CapAlertLedger.fromJson(await store.getJson(key));
    final alerts = evaluateCapAlerts([status], ledger);
    if (alerts.isEmpty) return;
    await store.setJson(key, ledger.toJson());
    for (final alert in alerts) {
      final text = capAlertText(alert, 'Food out', formatGbpCompact);
      await notifier.show(alert, text.title, text.body);
    }
  }

  /// Re-checks (debounced) whenever transactions change. Idempotent.
  void startWatching({Duration debounce = const Duration(milliseconds: 800)}) {
    _watch ??= txns.changes().listen((_) {
      _debounce?.cancel();
      _debounce = Timer(debounce, () {
        check().catchError((Object e) {
          debugPrint("Kerb caps: check failed: ${e.runtimeType}");
          return const <CapAlert>[];
        });
      });
    });
  }

  Future<void> stopWatching() async {
    _debounce?.cancel();
    _debounce = null;
    await _watch?.cancel();
    _watch = null;
  }
}
