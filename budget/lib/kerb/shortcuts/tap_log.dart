// Kerb: what each Apple Pay tap said when it was logged. He can rename a tap
// or change its amount before Monzo reports it; this is how sync still
// recognises it, and knows which amount is his own.
//
// Pure Dart apart from KerbStore.

import 'package:budget/kerb/kerb_store.dart';
import 'package:flutter/foundation.dart';

typedef LoggedTap = ({int pence, String merchant, DateTime time});

class TapLog {
  static const String storeKey = "applePay.taps";

  /// Longer than any normal sync looks back.
  static const Duration keep = Duration(days: 100);

  /// Goes up with each payment logged.
  static final ValueNotifier<int> added = ValueNotifier(0);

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

  /// The latest payment, to show that the automation works.
  static Future<LoggedTap?> last(KerbStore store) async {
    LoggedTap? latest;
    for (final LoggedTap t in (await load(store)).values) {
      if (latest == null || t.time.isAfter(latest.time)) latest = t;
    }
    return latest;
  }

  /// App transactionPk -> the category Kerb guessed for the tap, so a guess
  /// he left alone isn't taken for his choice.
  static Future<Map<String, String>> guesses(KerbStore store) async => {
        for (final e in (await store.getJson(storeKey) ?? const {}).entries)
          if (e.value case {"c": final String pk}) e.key: pk
      };

  static Future<void> add(KerbStore store, String pk, LoggedTap tap,
      {String? guess}) async {
    final Map<String, LoggedTap> taps = await load(store);
    final Map<String, String> guessed = await guesses(store);
    if (guess != null) guessed[pk] = guess;
    taps[pk] = tap;
    taps.removeWhere((_, t) => t.time.isBefore(tap.time.subtract(keep)));
    await store.setJson(storeKey, {
      for (final e in taps.entries)
        e.key: {
          "p": e.value.pence,
          "m": e.value.merchant,
          "t": e.value.time.toUtc().toIso8601String(),
          if (guessed[e.key] != null) "c": guessed[e.key],
        }
    });
    added.value++;
  }
}
