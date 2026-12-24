// Kerb: logs an Apple Pay payment as a Cashew transaction, instantly and
// without any prompt, then nudges with today's safe-to-spend.
//
//   1. dedupe repeated deliveries of the same event (same merchant and
//      amount within 2 minutes of an existing Apple Pay log);
//   2. dedupe against Monzo: if Monzo sync already imported the payment
//      (findDuplicate, +-36h), don't log it again;
//   3. category from MerchantCategoriser, else a default expense category;
//   4. insert, show "safe to spend today", re-check caps.
//
// A payment in another currency isn't logged: only Monzo knows what it cost
// in pounds. One on another bank's card goes to that card's account, not
// Monzo's. Best guesses are listed for review (monzo/sync_review.dart).
//
// Depends only on interfaces (ApplePayBackend, KerbTxnSource, KerbStore), so
// it is tested with fakes. The app wiring is in apple_pay_app.dart.

import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_service.dart';
import 'package:budget/kerb/shortcuts/apple_pay_card.dart';
import 'package:budget/kerb/shortcuts/apple_pay_event.dart';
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
  if (categories.any((c) => c.pk == CashewDefaultCategory.shopping)) {
    return CashewDefaultCategory.shopping;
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
  final List<WalletInfo> rest = wallets.where((w) => !isMonzo(w)).toList();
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
      final SafeToSpend? s = r.safeToSpend;
      final String description;
      if (s == null) {
        description = "Set up your payday budget to see what's safe to spend";
      } else if (s.isOverspent) {
        description = "Over budget by ${formatGbp(s.overBy)} this pay period. "
            "Safe to spend today: £0";
      } else {
        final String days = s.daysLeft == 1 ? "1 day" : "${s.daysLeft} days";
        description = "Safe to spend today: ${formatGbp(s.safeToSpendToday)}"
            " · $days to payday";
      }
      return (title: "Logged $what", description: description);
    case ApplePayLogStatus.alreadyFromMonzo:
      return (title: "Already logged from Monzo", description: what);
    case ApplePayLogStatus.duplicateDelivery:
      return null;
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

  Future<void> _lock = Future.value();

  /// Serialises logging so two deliveries of one event can't both insert.
  Future<T> _locked<T>(Future<T> Function() task) {
    final Future<T> result = _lock.then((_) => task());
    _lock = result.then((_) {}, onError: (_) {});
    return result;
  }

  void _show(ApplePayLogResult r) {
    final f = applePayFeedback(r);
    if (f != null) feedback?.call(f.title, f.description);
  }

  /// Logs a parsed URL / queue item, showing feedback for errors too.
  Future<ApplePayLogResult> logParsed(ApplePayParseResult parsed,
      {bool showFeedback = true}) async {
    final ApplePayEvent? event = parsed.event;
    if (event == null) {
      final r = ApplePayLogResult(ApplePayLogStatus.invalid,
          error: parsed.error ?? "Couldn't read the payment");
      debugPrint("Kerb Apple Pay: not logged (unreadable amount)");
      if (showFeedback) _show(r);
      return r;
    }
    return log(event, showFeedback: showFeedback);
  }

  Future<ApplePayLogResult> log(
    ApplePayEvent event, {
    bool showFeedback = true,
    bool recheckCaps = true,
  }) async {
    final ApplePayLogResult r = await _locked(() => _log(event));
    debugPrint("Kerb Apple Pay: ${r.status.name}");
    if (showFeedback) _show(r);
    if (r.status == ApplePayLogStatus.logged && recheckCaps) {
      try {
        await onLogged?.call();
      } catch (e) {
        debugPrint("Kerb Apple Pay: cap check failed: ${e.runtimeType}");
      }
    }
    return r;
  }

  Future<void> _flag(ApplePayEvent event, String text) => SyncReview.add(
      _store ?? KerbStore.instance,
      SyncReview(
          id: "tap-${event.time.toUtc().toIso8601String()}", text: text));

  Future<ApplePayLogResult> _log(ApplePayEvent event) async {
    final MonzoCards cards =
        await MonzoCards.load(_store ?? KerbStore.instance);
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
      return ApplePayLogResult(ApplePayLogStatus.duplicateDelivery,
          event: event, matchedId: repeat.id);
    }

    final DedupeEntry incoming = DedupeEntry(
      id: "incoming",
      amount: event.amount,
      time: event.time,
      merchant: event.merchant,
      source: KerbTxnOrigin.applePay,
      otherCard: otherCard,
    );
    final DedupeEntry? monzo = findDuplicate(
        incoming, nearby.where((e) => e.source == KerbTxnOrigin.monzo));
    if (monzo != null) {
      if (isUncertainMatch(incoming, monzo)) {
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
    final String? categoryPk = await (_categoriser ?? MerchantCategoriser(_store))
            .suggest(
                merchant: event.merchant,
                existingCategoryPks: {for (final c in categories) c.pk}) ??
        defaultExpenseCategoryPk(categories);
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
  Future<List<ApplePayLogResult>> logQueue(List<Map<dynamic, dynamic>> items,
      {Future<void> Function(Map<dynamic, dynamic> item)? onDone}) async {
    final List<ApplePayLogResult> results = [];
    for (final Map<dynamic, dynamic> item in items) {
      ApplePayLogResult r;
      try {
        r = await logParsed(applePayEventFromQueueItem(item, _clock()));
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
    if (items.isNotEmpty) {
      debugPrint("Kerb Apple Pay: processed ${items.length} queued item(s)");
    }
    return results;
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
