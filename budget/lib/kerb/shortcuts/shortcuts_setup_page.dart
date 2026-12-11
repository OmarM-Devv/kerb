// Kerb: Apple Pay auto-log setup guide. The content is ShortcutsSetupBody.
import 'package:budget/kerb/shortcuts/apple_pay_app.dart';
import 'package:budget/kerb/shortcuts/shortcuts_setup_body.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:flutter/material.dart';

class ShortcutsSetupPage extends StatelessWidget {
  const ShortcutsSetupPage({super.key});

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      title: "Apple Pay auto-log",
      dragDownToDismiss: true,
      listWidgets: [
        ShortcutsSetupBody(runTest: () => kerbApplePayLogger.runTest()),
      ],
    );
  }
}
