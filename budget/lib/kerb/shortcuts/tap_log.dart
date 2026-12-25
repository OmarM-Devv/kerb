// Kerb: what each Apple Pay tap said when it was logged. He can rename a tap
// or change its amount before Monzo reports it; this is how sync still
// recognises it, and knows which amount is his own.
//
// Pure Dart apart from KerbStore.

import 'package:budget/kerb/kerb_store.dart';

typedef LoggedTap = ({int pence, String merchant, DateTime time});

class TapLog {
  static const String storeKey = "applePay.taps";

  /// Longer than any normal sync looks back.
  static const Duration keep = Duration(days: 100);

  /// App transactionPk -> the tap as logged.
  static Future<Map<String, LoggedTap>> load(KerbStore store) async {
    final Map<String, LoggedTap> taps = {};
    (await store.getJson(storeKey) ?? const {}).forEach((pk, v) {
      if (v is! Map) return;
      final DateTime? time = DateTime.tryParse("${v["t"]}");
      if (v["p"] is! int || time == null) return;
      taps[pk] = (pence: v["p"] as int, merchant: "${v["m"]}", time: time);
    });
    return taps;
  }

  static Future<void> add(KerbStore store, String pk, LoggedTap tap) async {
    final Map<String, LoggedTap> taps = await load(store);
    taps[pk] = tap;
    taps.removeWhere((_, t) => t.time.isBefore(tap.time.subtract(keep)));
    await store.setJson(storeKey, {
      for (final e in taps.entries)
        e.key: {
          "p": e.value.pence,
          "m": e.value.merchant,
          "t": e.value.time.toUtc().toIso8601String(),
        }
    });
  }
}
