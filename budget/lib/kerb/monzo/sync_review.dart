// Kerb: payments Kerb couldn't place for certain. It notes the doubt here,
// and Monzo sync settings lists them for the user to check.
//
// [syncReviewsWaiting] is how many there are, for any screen to show.
//
// Pure Dart apart from KerbStore.

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/task_lock.dart';
import 'package:flutter/foundation.dart';

/// Payments waiting for him to check.
final ValueNotifier<int> syncReviewsWaiting = ValueNotifier<int>(0);

enum ReviewKind {
  /// Something to know or do by hand.
  note,

  /// A Monzo payment (id: [SyncReview.id]) counted as the row it looks like.
  match,

  /// The app and Monzo disagree on an amount.
  amount,

  /// Not added, because he may have deleted it before the restored backup.
  add,

  /// Was pending, and Monzo no longer lists it.
  gone,
}

class SyncReview {
  const SyncReview({
    required this.id,
    required this.text,
    this.kind = ReviewKind.note,
    this.matchedTo,
    this.monzoPence,
    this.appPence,
  });

  /// Stable, so the same doubt is only listed once.
  final String id;
  final String text;
  final ReviewKind kind;

  /// The app transactionPk in question.
  final String? matchedTo;

  /// [ReviewKind.amount] and [ReviewKind.gone] (Monzo's is then 0).
  final int? monzoPence, appPence;

  static String _pounds(int? pence) => formatGbp((pence ?? 0).abs() / 100);

  /// The two answers. [no] is null when there is nothing to choose.
  String get yes => switch (kind) {
        ReviewKind.note => "Done",
        ReviewKind.match => "Same payment",
        ReviewKind.amount => "Use ${_pounds(monzoPence)}",
        ReviewKind.add => "Add it",
        ReviewKind.gone => "It was cancelled",
      };
  String? get no => switch (kind) {
        ReviewKind.note => null,
        ReviewKind.match => "Separate payment",
        ReviewKind.amount => "Use ${_pounds(appPence)}",
        ReviewKind.add => "Leave it out",
        ReviewKind.gone => "Keep it",
      };

  static const String storeKey = "sync.review";
  static final TaskLock _lock = TaskLock();

  static Future<List<SyncReview>> load(KerbStore store) async {
    final List<SyncReview> all = [
      for (final MapEntry<String, dynamic> e
          in (await store.getJson(storeKey) ?? const {}).entries)
        if (e.value is Map && e.value["text"] is String)
          SyncReview(
            id: e.key,
            text: e.value["text"] as String,
            kind: ReviewKind.values.asNameMap()[e.value["kind"]] ??
                ReviewKind.note,
            matchedTo: e.value["pk"] as String?,
            monzoPence: e.value["monzo"] as int?,
            appPence: e.value["app"] as int?,
          ),
    ];
    syncReviewsWaiting.value = all.length;
    return all;
  }

  static Future<void> add(KerbStore store, SyncReview item) =>
      _edit(store, (all) {
        // Which payment it is comes before how much it was.
        if (item.kind == ReviewKind.amount &&
            all[item.id]?["kind"] == ReviewKind.match.name) return;
        all[item.id] = {
          "text": item.text,
          "kind": item.kind.name,
          if (item.matchedTo != null) "pk": item.matchedTo,
          if (item.monzoPence != null) "monzo": item.monzoPence,
          if (item.appPence != null) "app": item.appPence,
        };
      });

  static Future<void> remove(KerbStore store, String id) =>
      _edit(store, (all) => all.remove(id));

  /// One change at a time: sync and an Apple Pay tap can both add.
  static Future<void> _edit(
          KerbStore store, void Function(Map<String, dynamic>) change) =>
      _lock.run(() async {
        final Map<String, dynamic> all = {...?await store.getJson(storeKey)};
        final int before = all.length;
        change(all);
        if (before == 0 && all.isEmpty) return;
        await store.setJson(storeKey, all.isEmpty ? null : all);
        syncReviewsWaiting.value = all.length;
      });
}
