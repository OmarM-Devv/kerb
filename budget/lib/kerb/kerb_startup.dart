// Kerb: work that runs when the app opens and each time it comes back to
// the foreground. Wired in lib/main.dart via KerbLifecycle.
//
// Order matters:
//   1. pull Apple Pay taps queued by the App Intent (instant logs) and cash
//      tapped into the QuickAdd widget,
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
import 'package:budget/kerb/task_lock.dart';
import 'package:budget/kerb/widgets/cash_app.dart';
import 'package:budget/kerb/widgets/widget_publisher.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/openSnackbar.dart';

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
final TaskLock _queues = TaskLock();

void _tell(String title, String text) {
  if (snackbarKey.currentState == null) return;
  openSnackbar(SnackbarMessage(
      title: title, description: text, icon: Icons.payments_rounded));
}

Future<void> kerbOnAppOpen() async {
  if (appStateSettings["hasOnboarded"] != true) return;
  // --- 1. What he tapped in while Kerb was closed ---
  // Even while an earlier run is still busy with a slow sync: otherwise a
  // purchase added in between wouldn't show until the next time.
  await _queues.run(() async {
    await _safe("applePayQueue", kerbDrainApplePayQueue);
    await _safe("widget cash", () => drainQuickAdds(tell: _tell));
  });
  // --- end 1 ---
  if (_running) return foodMonitor.changed();
  _running = true;
  try {
    await _safe("weekly food", foodMonitor.refresh);
    await _safe("widgets", () async => widgetPublisher.start());

    // --- 2. Monzo sync (Monzo feature) ---
    // Throttled to once per 10 minutes, skipped when not connected.
    await _safe("monzo", monzoSyncOnAppOpen);
    // A withdrawal that has just come in may be cash he has already logged.
    await _safe("cash", settleCash);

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
    // iOS is about to suspend Kerb: the widgets are what he sees next.
    if (state == AppLifecycleState.paused) {
      _safe("widgets", widgetPublisher.flush);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
