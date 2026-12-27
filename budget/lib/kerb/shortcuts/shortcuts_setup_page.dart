// Kerb: Apple Pay auto-log setup guide. The content is ShortcutsSetupBody.
import 'dart:io';

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/shortcuts/apple_pay_app.dart';
import 'package:budget/kerb/shortcuts/shortcuts_setup_body.dart';
import 'package:budget/kerb/shortcuts/shortcuts_steps.dart';
import 'package:budget/kerb/shortcuts/tap_log.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

class ShortcutsSetupPage extends StatelessWidget {
  const ShortcutsSetupPage({super.key});

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      title: "Apple Pay auto-log",
      dragDownToDismiss: true,
      listWidgets: [
        ShortcutsSetupBody(
          iosMajor: !kIsWeb && Platform.isIOS
              ? iosMajorVersion(Platform.operatingSystemVersion)
              : null,
          openShortcuts: (url) =>
              launchUrl(url, mode: LaunchMode.externalApplication),
          lastTap: () => TapLog.last(KerbStore.instance),
          runTest: () => kerbApplePayLogger.runTest(),
        ),
      ],
    );
  }
}
