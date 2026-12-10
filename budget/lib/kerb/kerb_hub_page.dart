// Kerb: entry point for everything Kerb adds on top of Cashew.
// Opened from Settings > "Kerb". Each feature owns its own page.

import 'package:budget/kerb/caps/caps_page.dart';
import 'package:budget/kerb/monzo/monzo_settings_page.dart';
import 'package:budget/kerb/payday/payday_settings_page.dart';
import 'package:budget/kerb/shortcuts/shortcuts_setup_page.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:flutter/material.dart';

class KerbHubPage extends StatelessWidget {
  const KerbHubPage({super.key});

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      title: "Kerb",
      dragDownToDismiss: true,
      listWidgets: const [
        SettingsContainerOpenPage(
          openPage: PaydaySettingsPage(),
          title: "Payday budget",
          description: "Payday, expected income and overtime",
          icon: Icons.event_available_rounded,
        ),
        SettingsContainerOpenPage(
          openPage: CapsPage(),
          title: "Category caps",
          description: "Weekly or monthly limits with alerts",
          icon: Icons.speed_rounded,
        ),
        SettingsContainerOpenPage(
          openPage: MonzoSettingsPage(),
          title: "Monzo sync",
          description: "Read-only import from your Monzo account",
          icon: Icons.account_balance_rounded,
        ),
        SettingsContainerOpenPage(
          openPage: ShortcutsSetupPage(),
          title: "Apple Pay auto-log",
          description: "Log Apple Pay taps instantly with Shortcuts",
          icon: Icons.contactless_rounded,
        ),
      ],
    );
  }
}
