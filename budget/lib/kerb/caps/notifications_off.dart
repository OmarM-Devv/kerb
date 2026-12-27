// Kerb: says so when iPhone notifications are off, as limit alerts and the
// meal-prep reminder would otherwise just never appear.

import 'package:app_settings/app_settings.dart';
import 'package:budget/struct/notificationsGlobal.dart';
import 'package:budget/widgets/notificationsSettings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Null when it can't be told (Android, tests).
Future<bool?> _allowed() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return null;
  return (await flutterLocalNotificationsPlugin
          .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>()
          ?.checkPermissions())
      ?.isEnabled;
}

/// iOS only asks once. After that, only Settings can turn them on.
Future<void> _turnOn() async {
  if (await checkNotificationsPermissionAll()) return;
  await AppSettings.openAppSettings(type: AppSettingsType.notification);
}

/// Takes no space unless notifications are off.
class NotificationsOffNote extends StatefulWidget {
  const NotificationsOffNote(
      {super.key, this.allowed = _allowed, this.turnOn = _turnOn});
  final Future<bool?> Function() allowed;
  final Future<void> Function() turnOn;

  @override
  State<NotificationsOffNote> createState() => _NotificationsOffNoteState();
}

class _NotificationsOffNoteState extends State<NotificationsOffNote>
    with WidgetsBindingObserver {
  bool _off = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from Settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    bool? on;
    try {
      on = await widget.allowed();
    } catch (_) {
      // Unknown, so say nothing.
    }
    if (mounted) setState(() => _off = on == false);
  }

  @override
  Widget build(BuildContext context) {
    if (!_off) return const SizedBox.shrink();
    return ListTile(
      leading: const Icon(Icons.notifications_off_outlined),
      title: const Text(
          "Notifications are off, so Kerb can't warn you about a limit."),
      trailing: TextButton(
        onPressed: () async {
          await widget.turnOn();
          await _check();
        },
        child: const Text("Turn on"),
      ),
    );
  }
}
