// Kerb: app wiring for cap alerts: Cashew's database and its
// flutter_local_notifications plugin instance.
//
// iOS: Cashew's AppDelegate already sets the UNUserNotificationCenter
// delegate, and each notification asks to be presented in the foreground
// (presentAlert/presentBanner), so alerts show even while Kerb is open.
// Permission is requested through Cashew's own helper when Omar sets his
// first cap (CapsPage).

import 'package:budget/kerb/caps/cap_alerts.dart';
import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/food/food.dart' show foodOutPk;
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/struct/notificationsGlobal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class LocalNotificationCapNotifier implements CapAlertNotifier {
  const LocalNotificationCapNotifier();

  /// Kerb cap alerts use ids 7000-7999, away from Cashew's (0-14 daily
  /// reminders, 100+ upcoming transactions).
  static int idFor(CapAlert alert) =>
      7000 + (alert.categoryPk.hashCode.abs() % 499) * 2 +
      (alert.threshold >= 100 ? 1 : 0);

  @override
  Future<void> show(CapAlert alert, String title, String body) async {
    if (kIsWeb) return;
    const NotificationDetails details = NotificationDetails(
      android: AndroidNotificationDetails(
        'kerbCategoryCaps',
        'Category caps',
        channelDescription: 'Alerts at 80% and 100% of a category cap',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(
        threadIdentifier: 'kerbCategoryCaps',
        presentAlert: true,
        presentBanner: true,
        presentList: true,
        presentSound: true,
      ),
    );
    await flutterLocalNotificationsPlugin.show(
        idFor(alert), title, body, details,
        payload: alert.categoryPk == foodOutPk ? 'kerbFood' : 'kerbCaps');
  }
}

CapAlertService? _instance;

/// The app-wide cap alert service (database + local notifications).
CapAlertService get kerbCapAlerts => _instance ??= CapAlertService(
      txns: const DbKerbSources(),
      categories: const DbKerbSources(),
      notifier: const LocalNotificationCapNotifier(),
    );

/// Called from kerb_startup (app open and every resume): checks caps now and
/// keeps watching for new transactions while the app runs.
Future<void> kerbCheckCapAlerts() async {
  final CapAlertService service = kerbCapAlerts;
  service.startWatching();
  await service.check();
}
