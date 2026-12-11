// Kerb: reads Apple Pay payments queued by the "Log Apple Pay payment" App
// Intent. The Swift side appends {"merchant","amount","card","timestamp"}
// objects to UserDefaults; `drainPending` returns them and clears the queue.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel applePayChannel = MethodChannel('dev.omarm.kerb/applepay');

/// Pending items, oldest first. Anything unexpected (no native side on
/// Android or in tests, a platform error, a malformed reply) counts as
/// "nothing queued".
Future<List<Map<dynamic, dynamic>>> drainPendingApplePay(
    {MethodChannel channel = applePayChannel}) async {
  try {
    final List<dynamic>? raw =
        await channel.invokeListMethod<dynamic>('drainPending');
    if (raw == null) return const [];
    return [
      for (final dynamic item in raw)
        if (item is Map) item
    ];
  } on MissingPluginException {
    return const [];
  } on PlatformException catch (e) {
    debugPrint("Kerb Apple Pay: drainPending failed (${e.code})");
    return const [];
  }
}
