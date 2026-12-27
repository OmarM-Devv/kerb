// Kerb: reads Apple Pay payments queued by the "Log Apple Pay payment" App
// Intent. The Swift side appends {"merchant","amount","card","timestamp"}
// objects to UserDefaults. `pending` returns them without clearing anything;
// `clearPending` removes the ones Kerb has finished with, so a payment is
// never lost if Kerb is closed before it's saved.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel applePayChannel = MethodChannel('dev.omarm.kerb/applepay');

/// Pending items, oldest first. Anything unexpected (no native side on
/// Android or in tests, a platform error, a malformed reply) counts as
/// "nothing queued".
Future<List<Map<dynamic, dynamic>>> pendingApplePay(
    {MethodChannel channel = applePayChannel}) async {
  try {
    final List<dynamic>? raw =
        await channel.invokeListMethod<dynamic>('pending');
    if (raw == null) return const [];
    return [
      for (final dynamic item in raw)
        if (item is Map) item
    ];
  } on MissingPluginException {
    return const [];
  } on PlatformException catch (e) {
    debugPrint("Kerb Apple Pay: pending failed (${e.code})");
    return const [];
  }
}

/// Calls [drain] when a payment is queued while Kerb is running.
void onApplePayQueued(Future<void> Function() drain,
    {MethodChannel channel = applePayChannel}) {
  channel.setMethodCallHandler((call) async {
    if (call.method != 'queued') return;
    try {
      await drain();
    } catch (e) {
      debugPrint("Kerb Apple Pay: queue failed (${e.runtimeType})");
    }
  });
}

/// Removes one finished item from the queue. If this fails, the item is
/// offered again next time and recognised as a repeat.
Future<void> clearPendingApplePay(Map<dynamic, dynamic> item,
    {MethodChannel channel = applePayChannel}) async {
  try {
    await channel.invokeMethod<void>('clearPending', item);
  } on MissingPluginException {
    return;
  } on PlatformException catch (e) {
    debugPrint("Kerb Apple Pay: clearPending failed (${e.code})");
  }
}
