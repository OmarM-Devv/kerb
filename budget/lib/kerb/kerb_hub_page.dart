// Kerb: entry point for everything Kerb adds on top of Cashew.
// Opened from Settings > "Kerb". Each feature owns its own page.

import 'package:budget/kerb/bills/bills_page.dart';
import 'package:budget/kerb/emergency/emergency_page.dart';
import 'package:budget/kerb/food/food_card.dart';
import 'package:budget/kerb/savings/savings_page.dart';
import 'package:budget/kerb/kerb_startup.dart';
import 'package:budget/kerb/review/review_page.dart';
import 'package:budget/kerb/home/kerb_home_summary.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/setup/welcome.dart';
import 'package:budget/kerb/caps/caps_page.dart';
import 'package:budget/kerb/monzo/monzo_settings_page.dart';
import 'package:budget/kerb/payday/payday_settings_page.dart';
import 'package:budget/kerb/shortcuts/shortcuts_setup_page.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:flutter/material.dart';

class KerbHubPage extends StatefulWidget {
  const KerbHubPage({super.key, this.dashboard = false});
  final bool dashboard;

  @override
  State<KerbHubPage> createState() => _HubState();
}

class _HubState extends State<KerbHubPage> {
  @override
  void initState() {
    super.initState();
    refresh();
    if (widget.dashboard) kerbOnAppOpen();
  }

  Future<void> refresh() async {
    try {
      await monzoService.refreshStatus();
    } catch (_) {
      // Keychain can be unavailable while locked. Retry on the next sync.
    }
  }

  String statusLine(MonzoStatus s) {
    final last = s.lastSyncAt?.toLocal();
    return switch (s.phase) {
      MonzoPhase.connected => last == null
          ? 'Connected'
          : 'Last sync ${last.toString().substring(0, 16)}',
      MonzoPhase.syncing => 'Syncing…',
      MonzoPhase.waitingForLogin => 'Waiting for login',
      MonzoPhase.waitingForApproval => 'Approve in Monzo',
      MonzoPhase.needsReconnect => 'Reconnect to resume sync',
      _ => 'Connect Monzo for read-only imports',
    };
  }

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      title: "Kerb",
      backButton: !widget.dashboard,
      dragDownToDismiss: !widget.dashboard,
      listWidgets: [
        if (widget.dashboard) const FoodCard(),
        const KerbFundCard(),
        const SavingsCard(),
        if (widget.dashboard) const KerbHomeSummary(),
        if (widget.dashboard) const KerbBillsCard(),
        const SettingsContainerOpenPage(
            openPage: ReviewPage(),
            title: 'Review',
            description: '12 months of spending · Import Monzo CSV',
            icon: Icons.insights_rounded),
        ValueListenableBuilder(
            valueListenable: monzoService.status,
            builder: (_, status, __) => SettingsContainerOpenPage(
                openPage: const MonzoSettingsPage(),
                title: 'Monzo sync',
                description: statusLine(status),
                icon: Icons.account_balance_rounded)),
        const SettingsContainerOpenPage(
            openPage: KerbWelcome(edit: true),
            title: 'Food out & savings',
            description: 'Change weekly limit and goal',
            icon: Icons.restaurant_rounded),
        const SettingsContainerOpenPage(
          openPage: PaydaySettingsPage(),
          title: "Payday budget",
          description: "Payday, expected income and overtime",
          icon: Icons.event_available_rounded,
        ),
        const SettingsContainerOpenPage(
          openPage: BillsPage(),
          title: "Bills",
          description: "Rent and other fixed payments before payday",
          icon: Icons.receipt_long_rounded,
        ),
        const SettingsContainerOpenPage(
          openPage: CapsPage(),
          title: "Category caps",
          description: "Weekly or monthly limits with alerts",
          icon: Icons.speed_rounded,
        ),
        const SettingsContainerOpenPage(
          openPage: ShortcutsSetupPage(),
          title: "Apple Pay auto-log",
          description: "Log Apple Pay taps instantly with Shortcuts",
          icon: Icons.contactless_rounded,
        ),
      ],
    );
  }
}
