// Kerb: logs an Apple Pay payment as a Cashew transaction, instantly and
// without any prompt, then nudges with today's safe-to-spend.
//
//   1. dedupe repeated deliveries of the same event (same merchant and
//      amount within 2 minutes of an existing Apple Pay log). Monzo sync adds
//      back a real second purchase; nothing would for another bank's card, so
//      there only an instant repeat is dropped and a later one is flagged;
//   2. dedupe against Monzo: if Monzo sync already imported the payment
//      (fitTap), don't log it again;
//   3. category from MerchantCategoriser, else what Monzo called this
//      merchant last time, else Eating out for a known takeaway, else a default
//      expense category;
//   4. insert, show "safe to spend today", re-check caps.
//
// A payment in another currency isn't logged: only Monzo knows what it cost
// in pounds. One on another bank's card goes to that card's account, not
// Monzo's. Best guesses are listed for review (monzo/sync_review.dart).
//
// Depends only on interfaces (ApplePayBackend, KerbTxnSource, KerbStore), so
// it is tested with fakes. The app wiring is in apple_pay_app.dart.

import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/categorise/monzo_categories.dart';
import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/food/food.dart' show brandMatch;
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_dedupe.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_service.dart';
import 'package:budget/kerb/shortcuts/apple_pay_card.dart';
import 'package:budget/kerb/shortcuts/apple_pay_event.dart';
import 'package:budget/kerb/shortcuts/tap_log.dart';
import 'package:flutter/foundation.dart';

/// DedupeEntry.source values for transactions already in the app.
class KerbTxnOrigin {
  static const String applePay = "applePay";
  static const String monzo = "monzo";
}

abstract class ApplePayBackend {
  /// App transactions added by Apple Pay or Monzo dated within [window] of
  /// [time], with [DedupeEntry.source] set to a [KerbTxnOrigin] value.
  Future<List<DedupeEntry>> autoLoggedNear(DateTime time, Duration window);

  Future<List<CategoryInfo>> expenseCategories();

  /// The account to log to: Monzo's, or for [otherCard] (the name of a card
  /// that isn't Monzo's) the one [walletForCard] picks.
  Future<String> walletPk({String? otherCard});

  /// Inserts the transaction and returns its pk (null if it failed).
  Future<String?> insert({
    required String title,
    required double amount,
    required String note,
    required String categoryPk,
    required String walletPk,
    required DateTime date,
  });

  Future<void> delete(String transactionPk);
}

enum ApplePayLogStatus {
  logged,
  duplicateDelivery,
  alreadyFromMonzo,
  invalid,

  /// A restored backup is about to replace the database: logged after that.
  deferred,

  /// Not in pounds, so left for Monzo sync.
  foreignCurrency,
  noCategory,
  failed,
}

class ApplePayLogResult {
  const ApplePayLogResult(
    this.status, {
    this.event,
    this.transactionPk,
    this.categoryPk,
    this.matchedId,
    this.safeToSpend,
    this.error,
  });

  final ApplePayLogStatus status;
  final ApplePayEvent? event;
  final String? transactionPk;
  final String? categoryPk;

  /// The existing transaction this was a duplicate of.
  final String? matchedId;

  /// After this purchase; null when payday isn't set up.
  final SafeToSpend? safeToSpend;
  final String? error;
}

/// Repeated deliveries of one Apple Pay event arrive within this window.
const Duration applePayRepeatWindow = Duration(minutes: 2);

/// Falls back to Cashew's "Shopping" default if it exists, else the first
/// expense category. Null if there are no expense categories at all.
String? defaultExpenseCategoryPk(List<CategoryInfo> categories) {
  if (categories.isEmpty) return null;
  // General is Monzo's word for "don't know". It's only there once a payment
  // has needed it.
  for (final String pk in const [
    MonzoCategoryPk.general,
    CashewDefaultCategory.shopping
  ]) {
    if (categories.any((c) => c.pk == pk)) return pk;
  }
  final List<CategoryInfo> sorted = List.of(categories)
    ..sort((a, b) => a.order.compareTo(b.order));
  return sorted.first.pk;
}

typedef WalletInfo = ({String pk, String name});

/// Account for a payment on [otherCard] (null = Monzo or unknown card).
/// Monzo: the "Monzo" account, else the selected one. Another card: the
/// account named like it, else the selected one, else any that isn't Monzo.
/// Null when Monzo is the only account.
String? walletForCard(
    String? otherCard, List<WalletInfo> wallets, String selectedPk) {
  bool isMonzo(WalletInfo w) => w.name.trim().toLowerCase() == "monzo";
  if (otherCard == null) {
    return wallets.where(isMonzo).firstOrNull?.pk ?? selectedPk;
  }
  // Nor the cash account: no card pays from it.
  final List<WalletInfo> rest = wallets
      .where((w) => !isMonzo(w) && w.name.trim().toLowerCase() != "cash")
      .toList();
  final String card = " ${normaliseMerchant(otherCard)} ";
  for (final WalletInfo w in rest) {
    final String name = normaliseMerchant(w.name);
    if (name.length >= 3 && card.contains(" $name ")) return w.pk;
  }
  return (rest.where((w) => w.pk == selectedPk).firstOrNull ??
          rest.firstOrNull)
      ?.pk;
}

/// The existing Apple Pay log that [event] is a repeat delivery of, or null.
DedupeEntry? findRepeatDelivery(
    ApplePayEvent event, Iterable<DedupeEntry> existing) {
  final int pence = (event.amount * 100).round();
  final String merchant = normaliseMerchant(event.merchant);
  for (final DedupeEntry e in existing) {
    if (e.source != KerbTxnOrigin.applePay) continue;
    if (e.pence != pence) continue;
    if (normaliseMerchant(e.merchant) != merchant) continue;
    final Duration gap = e.time.toUtc().difference(event.time.toUtc()).abs();
    if (gap <= applePayRepeatWindow) return e;
  }
  return null;
}

String _safeText(SafeToSpend? s) {
  if (s == null) return "Open Kerb to see what's safe to spend today";
  if (s.isOverspent) {
    return "Over budget by ${formatGbp(s.overBy)} this pay period. "
        "Safe to spend today: £0";
  }
  final String days = s.daysLeft == 1 ? "1 day" : "${s.daysLeft} days";
  return "Safe to spend today: ${formatGbp(s.safeToSpendToday)}"
      " · $days to payday";
}

/// One message for several payments logged together.
({String title, String description}) applePaySummary(
    List<ApplePayLogResult> logged) {
  final int pence =
      logged.fold(0, (n, r) => n - (r.event!.amount * 100).round());
  return (
    title: "Logged ${logged.length} payments, ${formatGbp(pence / 100)}",
    description: _safeText(logged.last.safeToSpend)
  );
}

/// Snackbar text for a result, or null when nothing should be shown.
({String title, String? description})? applePayFeedback(ApplePayLogResult r) {
  final ApplePayEvent? e = r.event;
  final String what = e == null
      ? ""
      : e.merchant.isEmpty
          ? formatGbp(-e.amount)
          : "${formatGbp(-e.amount)} at ${e.merchant}";
  switch (r.status) {
    case ApplePayLogStatus.logged:
      return (title: "Logged $what", description: _safeText(r.safeToSpend));
    case ApplePayLogStatus.alreadyFromMonzo:
      return (title: "Already logged from Monzo", description: what);
    case ApplePayLogStatus.duplicateDelivery:
      return null;
    case ApplePayLogStatus.deferred:
      return (
        title: "Apple Pay payment saved",
        description: "Close and reopen Kerb to finish restoring your backup"
      );
    case ApplePayLogStatus.invalid:
    case ApplePayLogStatus.foreignCurrency:
      return (title: "Apple Pay payment not logged", description: r.error);
    case ApplePayLogStatus.noCategory:
      return (
        title: "Apple Pay payment not logged",
        description: "Add an expense category first"
      );
    case ApplePayLogStatus.failed:
      return (
        title: "Apple Pay payment not logged",
        description: "Something went wrong saving $what"
      );
  }
}

class ApplePayLogger {
  ApplePayLogger({
    required this.backend,
    required this.txns,
    KerbStore? store,
    MerchantCategoriser? categoriser,
    this.onLogged,
    this.feedback,
    DateTime Function()? clock,
  })  : _store = store,
        _categoriser = categoriser,
        _clock = clock ?? DateTime.now;

  final ApplePayBackend backend;
  final KerbTxnSource txns;
  final KerbStore? _store;
  final MerchantCategoriser? _categoriser;
  final DateTime Function() _clock;

  /// Called after a successful log (re-check caps).
  final Future<void> Function()? onLogged;

  /// Shows a snackbar.
  final void Function(String title, String? description)? feedback;

  KerbStore get _kerb => _store ?? KerbStore.instance;

  void _show(ApplePayLogResult r) {
    final f = applePayFeedback(r);
    if (f != null) feedback?.call(f.title, f.description);
  }

  /// Logs a parsed URL / queue item, showing feedback for errors too.
  Future<ApplePayLogResult> logParsed(ApplePayParseResult parsed,
      {bool showFeedback = true, bool recheckCaps = true}) async {
    final ApplePayEvent? event = parsed.event;
    if (event == null) {
      final r = ApplePayLogResult(ApplePayLogStatus.invalid,
          error: parsed.error ?? "Couldn't read the payment");
      debugPrint("Kerb Apple Pay: not logged (unreadable amount)");
      if (showFeedback) _show(r);
      return r;
    }
    return log(event, showFeedback: showFeedback, recheckCaps: recheckCaps);
  }

  Future<ApplePayLogResult> log(
    ApplePayEvent event, {
    bool showFeedback = true,
    bool recheckCaps = true,
  }) async {
    // The same lock as Monzo sync: neither may miss what the other is adding.
    final ApplePayLogResult r = await withMonzoImportsLock(() => _log(event));
    debugPrint("Kerb Apple Pay: ${r.status.name}");
    if (showFeedback) _show(r);
    if (r.status == ApplePayLogStatus.logged && recheckCaps) await _recheck();
    return r;
  }

  Future<void> _recheck() async {
    try {
      await onLogged?.call();
    } catch (e) {
      debugPrint("Kerb Apple Pay: cap check failed: ${e.runtimeType}");
    }
  }

  /// Monzo's category for the last payment it reported from [merchant].
  Future<String?> _lastMonzoCategory(String merchant) async {
    final String key = normaliseMerchant(merchant);
    if (key.isEmpty) return null;
    MonzoImportRecord? last;
    for (final MonzoImportRecord r
        in (await MonzoImportMap.load(_kerb)).records.values) {
      if (r.pence < 0 &&
          monzoCategoryToCashew[r.sourceCategory] != null &&
          (last == null || r.created.isAfter(last.created)) &&
          normaliseMerchant(r.merchant) == key) last = r;
    }
    return last?.sourceCategory;
  }

  Future<void> _flag(ApplePayEvent event, String text) => SyncReview.add(
      _kerb,
      SyncReview(
          id: "tap-${event.time.toUtc().toIso8601String()}", text: text));

  Future<ApplePayLogResult> _log(ApplePayEvent event) async {
    if (await kerbRestorePending(_kerb)) {
      final dynamic waiting = (await _kerb.getJson(deferredTapsKey))?["taps"];
      await _kerb.setJson(deferredTapsKey, {
        "taps": [if (waiting is List) ...waiting, event.toQueueItem()]
      });
      return ApplePayLogResult(ApplePayLogStatus.deferred, event: event);
    }
    final MonzoCards cards = await MonzoCards.load(_kerb);
    final bool otherCard = cards.isOther(event.card);
    if (event.foreignAmount != null) {
      final String what = event.merchant.isEmpty
          ? event.foreignAmount!
          : "${event.foreignAmount} at ${event.merchant}";
      if (otherCard) {
        await _flag(
            event,
            "$what (${event.card}) isn't in pounds, so Kerb didn't log it. "
            "Add it yourself in pounds.");
      }
      return ApplePayLogResult(ApplePayLogStatus.foreignCurrency,
          event: event,
          error: otherCard
              ? "$what isn't in pounds. Add it yourself."
              : "$what isn't in pounds. Monzo sync will add it.");
    }

    final List<DedupeEntry> nearby =
        await backend.autoLoggedNear(event.time, defaultDedupeWindow);

    final DedupeEntry? repeat = findRepeatDelivery(event, nearby);
    if (repeat != null) {
      if (!otherCard ||
          repeat.time.toUtc().difference(event.time.toUtc()).abs() <=
              instantWindow) {
        return ApplePayLogResult(ApplePayLogStatus.duplicateDelivery,
            event: event, matchedId: repeat.id);
      }
      await _flag(
          event,
          "Two ${formatGbp(-event.amount)} taps (${event.card}) within two "
          "minutes. Kerb logged both. If you only paid once, delete one.");
    }

    DedupeEntry? monzo;
    Fit? best;
    Duration bestGap = Duration.zero;
    for (final DedupeEntry e in nearby) {
      if (e.source != KerbTxnOrigin.monzo) continue;
      if (e.pence != (event.amount * 100).round()) continue;
      final Duration gap =
          e.time.toUtc().difference(event.time.toUtc()).abs();
      final Fit? fit = fitTap(
          sameAmount: true,
          tapMerchant: event.merchant,
          paymentMerchant: e.merchant,
          gap: gap,
          otherCard: otherCard);
      if (fit == null) continue;
      if (best == null ||
          fit.rank < best.rank ||
          fit.rank == best.rank && gap < bestGap) {
        (monzo, best, bestGap) = (e, fit, gap);
      }
    }
    if (monzo != null) {
      if (best!.unsure) {
        await _flag(
            event,
            "A ${formatGbp(-event.amount)} Apple Pay tap looks like the Monzo "
            "payment to ${monzo.merchant}, so it was counted once. If they "
            "were separate, add the tap yourself.");
      }
      return ApplePayLogResult(ApplePayLogStatus.alreadyFromMonzo,
          event: event, matchedId: monzo.id);
    }

    final List<CategoryInfo> categories = await backend.expenseCategories();
    final Set<String> pks = {for (final c in categories) c.pk};
    final String? categoryPk = await (_categoriser ?? MerchantCategoriser(_store))
            .suggest(
                merchant: event.merchant,
                monzoCategory: await _lastMonzoCategory(event.merchant),
                existingCategoryPks: pks) ??
        (brandMatch(normaliseMerchant(event.merchant)) &&
                pks.contains(CashewDefaultCategory.dining)
            ? CashewDefaultCategory.dining
            : defaultExpenseCategoryPk(categories));
    if (categoryPk == null) {
      return ApplePayLogResult(ApplePayLogStatus.noCategory, event: event);
    }

    final String? pk = await backend.insert(
      title: event.merchant,
      amount: event.amount,
      note: event.note,
      categoryPk: categoryPk,
      walletPk: await backend.walletPk(otherCard: otherCard ? event.card : null),
      date: event.time,
    );
    if (pk == null) {
      return ApplePayLogResult(ApplePayLogStatus.failed, event: event);
    }
    if (event.source != ApplePaySource.test) {
      await TapLog.add(_kerb, pk, (
        pence: (event.amount * 100).round(),
        merchant: event.merchant,
        time: event.time,
      ), guess: categoryPk);
    }

    SafeToSpend? safe;
    try {
      safe = await loadSafeToSpend(store: _store, txns: txns, now: _clock());
    } catch (e) {
      debugPrint("Kerb Apple Pay: safe-to-spend failed: ${e.runtimeType}");
    }
    return ApplePayLogResult(ApplePayLogStatus.logged,
        event: event,
        transactionPk: pk,
        categoryPk: categoryPk,
        safeToSpend: safe);
  }

  /// Logs every item queued by the App Intent. [onDone] is called for each
  /// one that's finished with; one that couldn't be saved stays queued.
  /// Several logged together get one message and one cap check.
  Future<List<ApplePayLogResult>> logQueue(List<Map<dynamic, dynamic>> items,
      {Future<void> Function(Map<dynamic, dynamic> item)? onDone}) async {
    final List<ApplePayLogResult> results = [];
    for (final Map<dynamic, dynamic> item in items) {
      ApplePayLogResult r;
      try {
        r = await logParsed(applePayEventFromQueueItem(item, _clock()),
            showFeedback: false, recheckCaps: false);
      } catch (e) {
        debugPrint("Kerb Apple Pay: save failed: ${e.runtimeType}");
        r = const ApplePayLogResult(ApplePayLogStatus.failed);
      }
      results.add(r);
      if (r.status != ApplePayLogStatus.failed &&
          r.status != ApplePayLogStatus.noCategory) {
        await onDone?.call(item);
      }
    }
    final List<ApplePayLogResult> logged = [
      for (final r in results)
        if (r.status == ApplePayLogStatus.logged) r
    ];
    if (logged.length > 1) {
      final s = applePaySummary(logged);
      feedback?.call(s.title, s.description);
    }
    for (final ApplePayLogResult r in results) {
      if (switch (r.status) {
        ApplePayLogStatus.logged => logged.length == 1,
        ApplePayLogStatus.alreadyFromMonzo => items.length == 1,
        ApplePayLogStatus.failed => r.event != null,
        _ => true,
      }) _show(r);
    }
    if (logged.isNotEmpty) await _recheck();
    if (items.isNotEmpty) {
      debugPrint("Kerb Apple Pay: processed ${items.length} queued item(s)");
    }
    return results;
  }

  /// Logs taps kept back while a restore was waiting. Quiet, as it runs while
  /// the app is starting. One that can't be saved is kept for next time.
  Future<void> logDeferred() async {
    final dynamic waiting = (await _kerb.getJson(deferredTapsKey))?["taps"];
    if (waiting is! List) return;
    final List<dynamic> left = [];
    for (final dynamic item in waiting) {
      if (item is! Map) continue;
      final ApplePayEvent? event =
          applePayEventFromQueueItem(item, _clock()).event;
      if (event == null) continue;
      try {
        final ApplePayLogResult r =
            await log(event, showFeedback: false, recheckCaps: false);
        if (r.status == ApplePayLogStatus.failed ||
            r.status == ApplePayLogStatus.noCategory) left.add(item);
      } catch (e) {
        debugPrint("Kerb Apple Pay: save failed: ${e.runtimeType}");
        left.add(item);
      }
    }
    await _kerb.setJson(deferredTapsKey, left.isEmpty ? null : {"taps": left});
  }

  /// "Test it": a £0.01 payment through the same path, then deleted again.
  Future<ApplePayLogResult> runTest() async {
    final ApplePayLogResult r = await log(
      ApplePayEvent(
        merchant: "Kerb test",
        amount: -0.01,
        card: "",
        time: _clock(),
        source: ApplePaySource.test,
      ),
      recheckCaps: false,
    );
    if (r.transactionPk != null) await backend.delete(r.transactionPk!);
    return r;
  }
}
