// Kerb: dedupe helpers shared between Monzo sync and Apple Pay auto-log.
//
// Two directions:
//   * Monzo sync sees an Apple Pay transaction already in the app -> it links
//     the Monzo id to it instead of inserting (done in monzo_sync.dart);
//   * an Apple Pay tap is logged AFTER Monzo already imported the same
//     payment -> the Apple Pay feature calls [monzoAlreadyHasMatch] and skips
//     inserting when it returns true.

import 'dart:async';

import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';

Future<void> _tail = Future<void>.value();

/// Serialises read-modify-write of the Monzo import map (KerbStore
/// "monzo.imports") between sync and [monzoAlreadyHasMatch].
Future<T> withMonzoImportsLock<T>(Future<T> Function() body) {
  final Completer<void> done = Completer<void>();
  final Future<void> previous = _tail;
  _tail = done.future;
  return previous.then((_) => body()).whenComplete(done.complete);
}

/// Returns the app transactionPk of an already-imported Monzo transaction
/// that [applePayEntry] duplicates (same amount to the penny, within the
/// dedupe window, similar merchant), or null.
///
/// When [claim] is true (default) the matched Monzo transaction is marked as
/// taken, so a second identical tap (two £3.20 coffees) is not swallowed by
/// the same Monzo transaction.
Future<String?> monzoMatchingTransactionPk(
  DedupeEntry applePayEntry, {
  KerbStore? store,
  bool claim = true,
}) {
  final KerbStore s = store ?? KerbStore.instance;
  return withMonzoImportsLock(() async {
    final MonzoImportMap map = await MonzoImportMap.load(s);
    final Map<String, MonzoImportRecord> candidates = {
      for (final MapEntry<String, MonzoImportRecord> e in map.records.entries)
        if (!e.value.deleted &&
            !e.value.linkedApplePay &&
            !e.value.claimedByApplePay)
          e.key: e.value,
    };
    final DedupeEntry incoming = applePayEntry.source == "monzo"
        ? DedupeEntry(
            id: applePayEntry.id,
            amount: applePayEntry.amount,
            time: applePayEntry.time,
            merchant: applePayEntry.merchant,
            source: "applePay",
          )
        : applePayEntry;
    final DedupeEntry? match = findDuplicate(
      incoming,
      candidates.entries.map((e) => DedupeEntry(
            id: e.key,
            amount: e.value.pence / 100,
            time: e.value.created,
            merchant: e.value.merchant,
            source: "monzo",
          )),
    );
    if (match == null) return null;
    final MonzoImportRecord record = map.records[match.id]!;
    if (claim) {
      record.claimedByApplePay = true;
      await map.save(s);
    }
    return record.pk;
  });
}

/// True when Monzo sync already imported this Apple Pay payment, so the
/// Apple Pay log must NOT be inserted (it would count twice).
Future<bool> monzoAlreadyHasMatch(
  DedupeEntry applePayEntry, {
  KerbStore? store,
  bool claim = true,
}) async =>
    await monzoMatchingTransactionPk(applePayEntry, store: store, claim: claim) !=
    null;
