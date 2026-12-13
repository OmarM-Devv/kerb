// Kerb: work that runs when the app opens and each time it comes back to
// the foreground. Wired in lib/main.dart via KerbLifecycle.
//
// Order matters:
//   1. pull Apple Pay taps queued by the App Intent (instant logs),
//   2. Monzo incremental sync (dedupes against step 1),
//   3. re-check category caps and fire 80% / 100% alerts.
// Every step is isolated: a failure in one never blocks the others or the app.

import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/food/food_app.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/struct/settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:budget/kerb/caps/cap_alerts_app.dart';
import 'package:budget/kerb/shortcuts/apple_pay_app.dart';

Future<void> _safe(String name, Future<void> Function() task) async {
  try {
    await task();
  } catch (e, s) {
    // Never log transaction data or tokens here, only the failure type.
    debugPrint("Kerb task '$name' failed: ${e.runtimeType}");
    if (kDebugMode) debugPrintStack(stackTrace: s);
  }
}

bool _running = false;

Future<void> kerbOnAppOpen() async {
  if (_running) return;
  if (appStateSettings["hasOnboarded"] != true) return;
  _running = true;
  try {
    // --- 1. Apple Pay pending queue (budgeting/shortcuts feature) ---
    await _safe("applePayQueue", kerbDrainApplePayQueue);
    await _safe("weekly food", foodMonitor.refresh);
    // --- end 1 ---

    // --- 2. Monzo sync (Monzo feature) ---
    // Throttled to once per 10 minutes, skipped when not connected.
    await _safe("monzo", monzoSyncOnAppOpen);

    foodMonitor.changed();
    _safe("pot totals", savings.refreshPots);
    // --- end 2 ---

    // --- 3. Category cap alerts (budgeting feature) ---
    await _safe("capAlerts", kerbCheckCapAlerts);
    // --- end 3 ---
  } finally {
    _running = false;
  }
}

class KerbLifecycle extends StatefulWidget {
  const KerbLifecycle({required this.child, super.key});
  final Widget child;

  @override
  State<KerbLifecycle> createState() => _KerbLifecycleState();
}

class _KerbLifecycleState extends State<KerbLifecycle>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Give the database and settings a moment to finish initialising.
    Future.delayed(const Duration(seconds: 2), () => _safe("open", kerbOnAppOpen));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _safe("resume", kerbOnAppOpen);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
