// Kerb: per-category caps (weekly / monthly / pay period) with progress and
// 80% / 100% alerts. The list and editor are CapsBody.
import 'package:budget/kerb/caps/caps_body.dart';
import 'package:budget/kerb/caps/notifications_off.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/notificationsSettings.dart';
import 'package:flutter/material.dart';

class CapsPage extends StatelessWidget {
  const CapsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      title: "Category caps",
      dragDownToDismiss: true,
      listWidgets: [
        const NotificationsOffNote(),
        CapsBody(
          txns: const DbKerbSources(),
          categories: const DbKerbSources(),
          // Cap alerts are local notifications: ask once, with Cashew's own
          // permission helper, when the first cap is set.
          onFirstCapSaved: () async {
            await checkNotificationsPermissionAll();
          },
        ),
      ],
    );
  }
}
