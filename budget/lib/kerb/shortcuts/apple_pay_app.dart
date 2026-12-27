// Kerb: app wiring for Apple Pay auto-log: Cashew's database, its global
// snackbar, and the two entry points called from kerb_links / kerb_startup.

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/caps/cap_alerts_app.dart';
import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/food/food_app.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/cashew_monzo_ledger.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/shortcuts/apple_pay_channel.dart';
import 'package:budget/kerb/shortcuts/apple_pay_event.dart';
import 'package:budget/kerb/shortcuts/apple_pay_logger.dart';
import 'package:budget/kerb/task_lock.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:drift/drift.dart';
import 'package:flutter/material.dart';

class DbApplePayBackend implements ApplePayBackend {
  const DbApplePayBackend();

  static String? _origin(MethodAdded? m) => switch (m) {
        MethodAdded.applePay => KerbTxnOrigin.applePay,
        MethodAdded.monzo => KerbTxnOrigin.monzo,
        _ => null,
      };

  @override
  Future<List<DedupeEntry>> autoLoggedNear(
      DateTime time, Duration window) async {
    final List<Transaction> rows = await (database.select(database.transactions)
          ..where((t) =>
              t.dateCreated.isBetweenValues(
                  time.subtract(window), time.add(window)) &
              (t.methodAdded.equalsValue(MethodAdded.applePay) |
                  t.methodAdded.equalsValue(MethodAdded.monzo))))
        .get();
    return [
      for (final Transaction t in rows)
        if (_origin(t.methodAdded) case final String origin)
          DedupeEntry(
            id: t.transactionPk,
            amount: t.amount,
            time: t.dateCreated,
            merchant: t.name,
            source: origin,
          )
    ];
  }

  @override
  Future<List<CategoryInfo>> expenseCategories() =>
      const DbKerbSources().getExpenseCategories();

  @override
  Future<String> walletPk({String? otherCard}) async {
    final List<TransactionWallet> wallets = await database.getAllWallets();
    return walletForCard(
            otherCard,
            [
              for (final TransactionWallet w in wallets)
                if (otherCard == null || (w.currency ?? "gbp") == "gbp")
                  (pk: w.walletPk, name: w.name)
            ],
            appStateSettings["selectedWalletPk"]?.toString() ?? "0") ??
        await CashewMonzoLedger.createGbpWallet(otherCard!);
  }

  @override
  Future<String?> insert({
    required String title,
    required double amount,
    required String note,
    required String categoryPk,
    required String walletPk,
    required DateTime date,
  }) async {
    final int? rowId = await database.createOrUpdateTransaction(
      Transaction(
        transactionPk: "-1",
        name: title,
        amount: amount,
        note: note,
        categoryFk: categoryPk,
        walletFk: walletPk,
        dateCreated: date,
        income: amount > 0,
        paid: true,
        skipPaid: false,
        methodAdded: MethodAdded.applePay,
      ),
      insert: true,
    );
    if (rowId == null) return null;
    return (await database.getTransactionFromRowId(rowId)).transactionPk;
  }

  @override
  Future<void> delete(String transactionPk) =>
      database.deleteTransaction(transactionPk);
}

void _snackbar(String title, String? description) {
  if (snackbarKey.currentState == null) return;
  openSnackbar(SnackbarMessage(
    title: title,
    description: description,
    icon: appStateSettings["outlinedIcons"] == true
        ? Icons.contactless_outlined
        : Icons.contactless_rounded,
    timeout: const Duration(milliseconds: 5000),
  ));
}

ApplePayLogger? _logger;

/// The app-wide Apple Pay logger (database + Cashew snackbar + cap alerts).
ApplePayLogger get kerbApplePayLogger => _logger ??= ApplePayLogger(
      backend: const DbApplePayBackend(),
      txns: const DbKerbSources(),
      onLogged: () => kerbCapAlerts.check(),
      feedback: _snackbar,
    );

// A queued tap can be the first app activity after payday. Ensure its
// snackbar has the new cycle's savings reserve before calculating the day.
Future<void> _prepareAllowance() async {
  final plan=savings.forecast;
  if(!savings.loaded || (plan!=null && !plan.period.contains(DateTime.now()))) {
    await foodMonitor.refresh();
  }
}

/// kerb://applepay?merchant=..&amount=..&card=.. (Shortcuts "Open URLs").
/// Links arrive before Cashew's onboarding check, so ignore them until
/// onboarding is done.
Future<void> kerbHandleApplePayLink(Uri uri) async {
  if (appStateSettings["hasOnboarded"] != true) {
    debugPrint("Kerb Apple Pay: link ignored, not onboarded");
    return;
  }
  await _prepareAllowance();
  await kerbApplePayLogger.logParsed(applePayEventFromUri(uri, DateTime.now()));
}

/// Taps that came by link between restoring a backup and reopening Kerb.
Future<void> kerbLogDeferredTaps() => kerbApplePayLogger.logDeferred();

final TaskLock _drainLock = TaskLock();
bool _listening = false;

/// Logs everything the App Intent queued. Runs on app open and every resume
/// (kerb_startup section 1), then as each payment comes in while Kerb is
/// running. Each payment leaves the queue only once it's saved.
Future<void> kerbDrainApplePayQueue() {
  if (!_listening) {
    _listening = true;
    onApplePayQueued(kerbDrainApplePayQueue);
  }
  return _drainLock.run(_drain);
}

Future<void> _drain() async {
  // The old database is about to be replaced: keep the taps for the new one.
  if (await kerbRestorePending(KerbStore.instance)) return;
  await kerbLogDeferredTaps();
  final List<Map<dynamic, dynamic>> items = await pendingApplePay();
  if (items.isEmpty) return;
  await _prepareAllowance();
  await kerbApplePayLogger.logQueue(items, onDone: clearPendingApplePay);
}
