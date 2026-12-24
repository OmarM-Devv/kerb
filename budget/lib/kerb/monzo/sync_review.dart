// Kerb: payments Kerb couldn't place for certain. It keeps one row, notes
// the doubt here, and Monzo sync settings lists them for the user to check.
//
// Pure Dart apart from KerbStore.

import 'package:budget/kerb/kerb_store.dart';

class SyncReview {
  const SyncReview({required this.id, required this.text, this.matchedTo});

  /// Stable, so the same doubt is only listed once.
  final String id;
  final String text;

  /// Set when a Monzo payment (id: [id]) was matched to this app
  /// transactionPk and may be a separate payment.
  final String? matchedTo;

  static const String storeKey = "sync.review";
  static Future<void> _tail = Future<void>.value();

  static Future<List<SyncReview>> load(KerbStore store) async => [
        for (final MapEntry<String, dynamic> e
            in (await store.getJson(storeKey) ?? const {}).entries)
          if (e.value is Map && e.value["text"] is String)
            SyncReview(
                id: e.key,
                text: e.value["text"] as String,
                matchedTo: e.value["pk"] as String?),
      ];

  static Future<void> add(KerbStore store, SyncReview item) =>
      _edit(store, (all) {
        all[item.id] = {
          "text": item.text,
          if (item.matchedTo != null) "pk": item.matchedTo,
        };
      });

  static Future<void> remove(KerbStore store, String id) =>
      _edit(store, (all) => all.remove(id));

  /// One change at a time: sync and an Apple Pay tap can both add.
  static Future<void> _edit(
      KerbStore store, void Function(Map<String, dynamic>) change) {
    final Future<void> job = _tail.then((_) async {
      final Map<String, dynamic> all = {...?await store.getJson(storeKey)};
      change(all);
      await store.setJson(storeKey, all.isEmpty ? null : all);
    });
    _tail = job.catchError((_) {});
    return job;
  }
}
