// Kerb: an Apple Pay payment reported by the iOS Shortcuts "Transaction"
// automation, and parsing of its two delivery formats:
//   kerb://applepay?merchant=<>&amount=<>&card=<>      (Open URLs action)
//   {"merchant","amount","card","timestamp"}           (App Intent queue)
//
// Pure Dart, unit-tested directly.

import 'package:budget/kerb/payday/money.dart';

enum ApplePaySource { url, appIntent, test }

class ApplePayEvent {
  const ApplePayEvent({
    required this.merchant,
    required this.amount,
    required this.card,
    required this.time,
    required this.source,
  });

  final String merchant;

  /// Signed pounds; Apple Pay payments are spending, so always negative.
  final double amount;

  /// Card or pass name from Wallet, e.g. "Monzo".
  final String card;
  final DateTime time;
  final ApplePaySource source;

  String get note => card.isEmpty ? "Apple Pay" : "Apple Pay · $card";
}

/// Either an event or the reason it couldn't be read.
class ApplePayParseResult {
  const ApplePayParseResult.ok(ApplePayEvent this.event) : error = null;
  const ApplePayParseResult.error(String this.error) : event = null;

  final ApplePayEvent? event;
  final String? error;
}

/// Spending amount for an Apple Pay payment: "£3.40" -> -3.40. Null when the
/// amount can't be read or is zero.
double? parseApplePayAmount(String? raw) {
  final double? magnitude = parseMoneyMagnitude(raw);
  if (magnitude == null || magnitude == 0) return null;
  return -magnitude;
}

String _clean(String? s) =>
    (s ?? "").replaceAll(RegExp(r"\s+"), " ").trim();

ApplePayParseResult _build({
  required String? merchant,
  required dynamic amount,
  required String? card,
  required DateTime time,
  required ApplePaySource source,
}) {
  final String rawAmount = amount == null ? "" : amount.toString();
  final double? value = parseApplePayAmount(rawAmount);
  if (value == null) {
    return ApplePayParseResult.error(rawAmount.trim().isEmpty
        ? "No amount was sent"
        : "Couldn't read the amount \"${_clean(rawAmount)}\"");
  }
  return ApplePayParseResult.ok(ApplePayEvent(
    merchant: _clean(merchant),
    amount: value,
    card: _clean(card),
    time: time,
    source: source,
  ));
}

DateTime? _parseTimestamp(dynamic raw) {
  if (raw is! String || raw.trim().isEmpty) return null;
  final DateTime? t = DateTime.tryParse(raw.trim());
  return t?.toLocal();
}

/// kerb://applepay?merchant=..&amount=..&card=..[&timestamp=ISO8601]
/// Parameter names are case-insensitive ("Merchant" works too).
ApplePayParseResult applePayEventFromUri(Uri uri, DateTime now) {
  final Map<String, String> p = {
    for (final e in uri.queryParameters.entries) e.key.toLowerCase(): e.value
  };
  return _build(
    merchant: p["merchant"],
    amount: p["amount"],
    card: p["card"] ?? p["cardorpass"] ?? p["pass"],
    time: _parseTimestamp(p["timestamp"]) ?? now,
    source: ApplePaySource.url,
  );
}

/// One item from the App Intent's pending queue.
ApplePayParseResult applePayEventFromQueueItem(Map<dynamic, dynamic> item,
    DateTime now) {
  return _build(
    merchant: item["merchant"]?.toString(),
    amount: item["amount"],
    card: item["card"]?.toString(),
    time: _parseTimestamp(item["timestamp"]) ?? now,
    source: ApplePaySource.appIntent,
  );
}
