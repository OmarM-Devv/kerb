// Kerb: entry point for everything Kerb adds on top of Cashew. As the first
// tab it is the home screen; from Settings > "Kerb" it is a plain list. Each
// feature owns its own page.

import 'package:budget/colors.dart';
import 'package:budget/functions.dart';
import 'package:budget/kerb/bills/bills_page.dart';
import 'package:budget/kerb/caps/caps_page.dart';
import 'package:budget/kerb/emergency/emergency_page.dart';
import 'package:budget/kerb/food/food_app.dart';
import 'package:budget/kerb/food/food_card.dart';
import 'package:budget/kerb/glance/glance_math.dart';
import 'package:budget/kerb/glance/glance_source.dart';
import 'package:budget/kerb/home/ask_card_view.dart';
import 'package:budget/kerb/home/home_view.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/home/kerb_home_summary.dart';
import 'package:budget/kerb/kerb_startup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_settings_page.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/payday/payday_settings_page.dart';
import 'package:budget/kerb/review/data.dart';
import 'package:budget/kerb/review/review_page.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/savings/savings_page.dart';
import 'package:budget/kerb/setup/welcome.dart';
import 'package:budget/kerb/shortcuts/shortcuts_setup_page.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

const String _firstSeedKey = 'theme.seed.v1', _seedStepKey = 'theme.seed.v2';

/// Kerb's earlier default accents: Cashew's navy, then a blue.
final String oldSeed = toHexString(const Color(0xFF1B447A))!;
final String blueSeed = toHexString(const Color(0xFF3B6E9C))!;
final String newSeed = toHexString(KerbColors.seed)!;

/// The accent colour is saved on first launch, so changing the default does
/// nothing for a phone that already has Kerb. Once only: swap an old default
/// for the new one. A colour he picked himself is left alone.
Future<void> updateSeedOnce(KerbStore store, Object? saved,
    Future<void> Function(String seed) apply) async {
  if (await store.getString(_seedStepKey) != null) return;
  // Navy after the first swap means he chose it.
  final bool chosen = await store.getString(_firstSeedKey) != null;
  if (saved == blueSeed || (saved == oldSeed && !chosen)) await apply(newSeed);
  await store.setString(_seedStepKey, 'done');
}

/// Payments the bank sync wants a second look at. The row hides at zero.
final ValueListenable<int> paymentsToCheck = syncReviewsWaiting;

/// One question per app open, so this lives as long as the app does.
final AskSession _ask = AskSession(glance.choose);

class KerbHubPage extends StatefulWidget {
  const KerbHubPage({super.key, this.dashboard = false});
  final bool dashboard;

  @override
  State<KerbHubPage> createState() => _HubState();
}

class _HubState extends State<KerbHubPage> {
  /// Saved need or want answers; null until read.
  Map<String, dynamic>? _choices;

  @override
  void initState() {
    super.initState();
    refresh();
    if (!widget.dashboard) return;
    glance.addListener(_loadChoices);
    _loadChoices();
    _updateSeed();
    kerbOnAppOpen();
  }

  @override
  void dispose() {
    glance.removeListener(_loadChoices);
    super.dispose();
  }

  Future<void> _loadChoices() async {
    final choices = await KerbStore.instance.getJson(choicesKey) ?? {};
    if (mounted) setState(() => _choices = choices);
  }

  Future<void> _updateSeed() async {
    try {
      await updateSeedOnce(
          KerbStore.instance,
          appStateSettings["accentColor"],
          (seed) =>
              updateSettings("accentColor", seed, updateGlobalState: true));
    } catch (e) {
      debugPrint('Kerb seed: ${e.runtimeType}');
    }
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

  /// The way into each feature. Inside a card the rows take its colour.
  List<Widget> _settingsRows([Color? background]) => [
        SettingsContainerOpenPage(
            backgroundColor: background,
            openPage: const ReviewPage(),
            title: 'Review',
            description: '12 months of spending · Import Monzo CSV',
            icon: Icons.insights_rounded),
        ValueListenableBuilder(
            valueListenable: monzoService.status,
            builder: (_, status, __) => SettingsContainerOpenPage(
                backgroundColor: background,
                openPage: const MonzoSettingsPage(),
                title: 'Monzo sync',
                description: statusLine(status),
                icon: Icons.account_balance_rounded)),
        SettingsContainerOpenPage(
            backgroundColor: background,
            openPage: const KerbWelcome(edit: true),
            title: 'Food out & savings',
            description: 'Change weekly limit and goal',
            icon: Icons.restaurant_rounded),
        SettingsContainerOpenPage(
          backgroundColor: background,
          openPage: const PaydaySettingsPage(),
          title: "Payday budget",
          description: "Payday, expected income and overtime",
          icon: Icons.event_available_rounded,
        ),
        SettingsContainerOpenPage(
          backgroundColor: background,
          openPage: const BillsPage(),
          title: "Bills",
          description: "Rent and other fixed payments before payday",
          icon: Icons.receipt_long_rounded,
        ),
        SettingsContainerOpenPage(
          backgroundColor: background,
          openPage: const CapsPage(),
          title: "Category caps",
          description: "Weekly or monthly limits with alerts",
          icon: Icons.speed_rounded,
        ),
        SettingsContainerOpenPage(
          backgroundColor: background,
          openPage: const ShortcutsSetupPage(),
          title: "Apple Pay auto-log",
          description: "Log Apple Pay taps instantly with Shortcuts",
          icon: Icons.contactless_rounded,
        ),
      ];

  @override
  Widget build(BuildContext context) => widget.dashboard ? _home() : _list();

  Widget _list() => PageFramework(
        title: "Kerb",
        dragDownToDismiss: true,
        listWidgets: [
          const KerbFundCard(),
          const SavingsCard(),
          ..._settingsRows(),
        ],
      );

  Widget _home() => ListenableBuilder(
      listenable:
          Listenable.merge([glance, foodState, savings, monzoService.status]),
      builder: (context, _) {
        final KerbColors c = KerbColors.of(context);
        final DateTime now = DateTime.now();
        final MonzoStatus status = monzoService.status.value;
        final String? updated = homeUpdatedText(status, now);
        final food = foodState.value?.food;
        final choices = _choices;
        return PageFramework(
          title: "Kerb",
          expandedHeight: 56,
          backButton: false,
          // Lines the title up with the cards; the framework sets it further in.
          titleWidget: Transform.translate(
            offset: const Offset(-6, 0),
            child: KerbText("Kerb", 22, 28,
                bold: true, color: c.ink, scaler: TextScaler.noScaling),
          ),
          backgroundColor: c.page,
          appBarBackgroundColor: c.page,
          appBarBackgroundColorStart: c.page,
          actions: [
            if (updated != null)
              Center(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 18),
                  child: KerbText(updated, 13, 17,
                      color: c.ink2, scaler: TextScaler.noScaling),
                ),
              ),
          ],
          listWidgets: [
            KerbHomeView(
              data: glance.value,
              status: status,
              entries: glance.entries,
              now: now,
              ask: _ask,
              kindOf: food == null || choices == null
                  ? null
                  : (e) => kindOf(e, choices, food.rules),
              billsShort: savings.shortfall != null,
              safeToSpend: const KerbHomeSummary(),
              toCheck: paymentsToCheck,
              plans: [
                if (food != null)
                  FoodRow(
                      food: food,
                      first: true,
                      onTap: () => pushRoute(context, const FoodPage())),
                if (savings.loaded) const SavingsCard.row(),
              ],
              fund: const KerbCardTheme(child: KerbFundCard()),
              bills: const KerbCardTheme(child: KerbBillsCard()),
              settings: _settingsRows(c.card),
              onReview: () => pushRoute(context, const ReviewPage()),
              onConnect: () => pushRoute(context, const MonzoSettingsPage()),
              onUpdate: monzoService.syncNow,
              onCheck: () => pushRoute(context, const MonzoSettingsPage()),
              onSeeAll: () => PageNavigationFramework.changePage(context, 1,
                  switchNavbar: true),
            ),
            // With PageFramework's own 15 this leaves 90 below the last row,
            // so the + button never hides it.
            const SizedBox(height: 75),
          ],
        );
      });
}
