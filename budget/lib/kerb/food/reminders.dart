import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/struct/notificationsGlobal.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

const reminderDetails = NotificationDetails(
    android: AndroidNotificationDetails('kerbPlans', 'Kerb reminders'),
    iOS: DarwinNotificationDetails(
        presentAlert: true, presentBanner: true, presentSound: true));

Future<void> scheduleReminder(
    int id, DateTime when, String title, String text, String payload) async {
  await flutterLocalNotificationsPlugin.zonedSchedule(
      id, title, text, tz.TZDateTime.from(when, tz.local), reminderDetails,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: payload,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime);
}

Future<void> schedulePrep(FoodWeek food, DateTime now) async {
  final next = nextPrepReminder(now, food.day);
  final spent = food.week.contains(next) ? food.last : food.spent;
  // Refresh the first estimate whenever the ledger changes. Further weeks
  // use a generic reminder so stale figures are never repeated.
  for (int i = 0; i < 5; i++) {
    await scheduleReminder(
        8100 + i,
        DateTime(next.year, next.month, next.day + 7 * i, 9),
        'Meal prep day',
        i == 0
            ? 'Last week: ${formatGbpCompact(spent / 100)} on eating out at last update. Pack a lunch today.'
            : 'Prep your meals and check last week’s eating out in Kerb.',
        'kerbPrep');
  }
}
