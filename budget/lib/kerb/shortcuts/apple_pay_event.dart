// Kerb: an Apple Pay payment reported by the iOS Shortcuts "Transaction"
// automation, and parsing of its two delivery formats:
//   kerb://applepay?merchant=<>&amount=<>&card=<>      (Open URLs action)
//   {"merchant","amount","card","timestamp"}           (App Intent queue)
//
// Pure Dart, unit-tested directly.

import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/shortcuts/apple_pay_card.dart';

enum ApplePaySource { url, appIntent, test }

class ApplePayEvent {
  const ApplePayEvent({
    required this.merchant,
    required this.amount,
    required this.card,
    required this.time,
    required this.source,
    this.foreignAmount,
  });

  final String merchant;

  /// Signed pounds; Apple Pay payments are spending, so always negative.
  /// 0 when [foreignAmount] is set: the cost in pounds isn't known.
  final double amount;

  /// Card or pass name from Wallet, e.g. "Monzo".
  final String card;
  final DateTime time;
  final ApplePaySource source;

  /// The amount as iOS sent it, when it isn't in pounds ("€12.50").
  final String? foreignAmount;

  String get note => applePayNote(card);

  /// In the App Intent queue's format, see [applePayEventFromQueueItem].
  Map<String, String> toQueueItem() => {
        "merchant": merchant,
        "amount": foreignAmount ?? amount.abs().toStringAsFixed(2),
        "card": card,
        "timestamp": time.toUtc().toIso8601String(),
      };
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

/// True for a readable amount in another currency: "€12.50", "US$5", "12 EUR".
/// parseMoneyMagnitude ignores the symbol, so check this first.
bool isForeignAmount(String raw) {
  final String rest = raw
      .replaceAll(RegExp(r"gbp|pounds?|sterling|£", caseSensitive: false), "")
      .replaceAll(RegExp(r"[\d.,\s'’()+\-−\u200e\u200f]"), "");
  return RegExp(r"\d").hasMatch(raw) &&
      RegExp(r"^(\p{L}{0,3}\p{Sc}\p{L}{0,3}|\p{L}{2,3})$", unicode: true)
          .hasMatch(rest);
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
  final bool foreign = isForeignAmount(rawAmount);
  final double? value = foreign ? 0 : parseApplePayAmount(rawAmount);
  if (value == null) {
    return ApplePayParseResult.error(rawAmount.trim().isEmpty
        ? "No amount was sent"
        : "Couldn't read the amount \"${_clean(rawAmount)}\"");
  }
  return ApplePayParseResult.ok(ApplePayEvent(
    // Blank, not "Unknown merchant" (older Shortcuts action): blank matches
    // whichever merchant Monzo reports.
    merchant: _clean(merchant).toLowerCase() == "unknown merchant"
        ? ""
        : _clean(merchant),
    amount: value,
    foreignAmount: foreign ? _clean(rawAmount) : null,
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
