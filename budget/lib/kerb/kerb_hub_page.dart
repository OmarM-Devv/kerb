// Kerb: entry point for everything Kerb adds on top of Cashew. As the first
// tab it is the home screen; from Settings > "Kerb" it is the settings list. Each
// feature owns its own page.

import 'package:budget/colors.dart';
import 'package:budget/functions.dart';
import 'package:budget/kerb/bills/bills_page.dart';
import 'package:budget/kerb/caps/caps_page.dart';
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/emergency/emergency_page.dart';
import 'package:budget/kerb/food/food_app.dart';
import 'package:budget/kerb/food/food_card.dart';
import 'package:budget/kerb/glance/glance_math.dart';
import 'package:budget/kerb/glance/glance_source.dart';
import 'package:budget/kerb/home/ask_card_view.dart';
import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/home_view.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/home/kerb_home_summary.dart';
import 'package:budget/kerb/home/setup_view.dart';
import 'package:budget/kerb/home/sort_sheet.dart';
import 'package:budget/kerb/kerb_startup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_settings_page.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_settings_page.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/review/review_page.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/savings/savings_page.dart';
import 'package:budget/kerb/setup/welcome.dart';
import 'package:budget/kerb/shortcuts/shortcuts_setup_page.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:budget/pages/addTransactionPage.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/openPopup.dart' show RoutesToPopAfterDelete;
import 'package:budget/widgets/openSnackbar.dart';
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
final AskSession _ask = AskSession(glance.choose, skip: glance.skip);

/// Away for this long and coming back counts as opening the app again.
const Duration _awhile = Duration(minutes: 15);

/// Moves one payment to another category, and remembers it for the merchant.
Future<void> fixCategory(Entry e, String categoryPk,
    [String? subCategoryPk]) async {
  await database.moveTransactionsToCategory(
      await database.getTransactionsFromPk([e.pk!]),
      categoryPk,
      subCategoryPk,
      true);
  await MerchantCategoriser().learn(e.name, categoryPk);
}

class KerbHubPage extends StatefulWidget {
  const KerbHubPage({super.key, this.dashboard = false, this.update});
  final bool dashboard;

  /// Fetches new payments. Tests replace it.
  final Future<void> Function()? update;

  @override
  State<KerbHubPage> createState() => _HubState();
}

class _HubState extends State<KerbHubPage> with WidgetsBindingObserver {
  /// What's set up; null until read.
  SetupFacts? _facts;
  DateTime? _left;

  @override
  void initState() {
    super.initState();
    refresh();
    _loadFacts();
    kerbBudgetSettingsChanged.addListener(_loadFacts);
    // An Apple Pay tap reaches the figures without a settings change.
    glance.addListener(_loadFacts);
    if (!widget.dashboard) return;
    WidgetsBinding.instance.addObserver(this);
    _updateSeed();
    kerbOnAppOpen();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    glance.removeListener(_loadFacts);
    kerbBudgetSettingsChanged.removeListener(_loadFacts);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final DateTime? left = _left;
    if (state == AppLifecycleState.paused) {
      _left = DateTime.now();
    } else if (state == AppLifecycleState.resumed && left != null) {
      _left = null;
      if (DateTime.now().difference(left) > _awhile) _ask.reopened();
    }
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

  Future<void> _loadFacts() async {
    final facts = await SetupFacts.load(KerbStore.instance, DateTime.now());
    if (mounted) setState(() => _facts = facts);
  }

  Future<void> _skip(SetupStep step) async {
    await SetupFacts.skip(KerbStore.instance, step);
    await _loadFacts();
  }

  /// Pulling down, or "Update now". Says so when it didn't work.
  Future<void> _update() async {
    if (widget.update != null) return widget.update!();
    String? problem;
    try {
      final bool synced = await monzoService.syncNow() != null;
      final MonzoStatus s = monzoService.status.value;
      if (!synced &&
          (s.phase == MonzoPhase.connected ||
              s.phase == MonzoPhase.needsReconnect)) {
        problem = s.message;
      }
    } catch (e) {
      debugPrint('Kerb update: ${e.runtimeType}');
      problem = 'Try again in a moment.';
    }
    if (problem != null) {
      openSnackbar(SnackbarMessage(
          title: 'Not updated',
          description: problem,
          icon: Icons.sync_problem_rounded));
    }
    await foodMonitor.refresh();
  }

  void _open(SettingsPage page) => pushRoute(
      context,
      switch (page) {
        SettingsPage.payday => const PaydaySettingsPage(),
        SettingsPage.food => const KerbWelcome(edit: true),
        SettingsPage.bills => const BillsPage(),
        SettingsPage.bank => const MonzoSettingsPage(),
        SettingsPage.review => const ReviewPage(),
        SettingsPage.caps => const CapsPage(),
        SettingsPage.applePay => const ShortcutsSetupPage(),
        SettingsPage.goal => const KerbWelcome(edit: true, goalOnly: true),
        SettingsPage.fund => const EmergencyFundPage(),
      });

  Future<void> _onMerchant(Merchant m) async {
    final Sorter? sorter = glance.sorter;
    if (sorter == null) return;
    final Entry e = m.visits.first;
    final SortAction? action = await showSortSheet(context,
        name: m.name,
        detail: '${formatGbp(m.total / 100)} '
            '${m.visits.length == 1 ? 'in' : 'over'} '
            '${paymentCount(m.visits.length)}',
        kind: sorter.kind(e),
        guessed: sorter.guessed(e),
        canSort: m.key.isNotEmpty,
        // One payment here: its category can be fixed in the same place.
        category: m.visits.length == 1 && e.pk != null ? e.category : null);
    if (action != null) await _act(e, action);
  }

  Future<void> _onEntry(Entry e) async {
    final Sorter? sorter = glance.sorter;
    if (sorter == null) return;
    final SortAction? action = await showSortSheet(context,
        name: e.name,
        detail: '${formatGbp(e.pence.abs() / 100)} '
            '${e.pence > 0 ? 'in ' : ''}on ${formatShortDate(e.when)}',
        kind: sorter.kind(e),
        guessed: sorter.guessed(e),
        canSort: e.pence < 0 && e.key.isNotEmpty,
        category: e.pk == null ? null : e.category);
    if (action != null) await _act(e, action);
  }

  Future<void> _act(Entry e, SortAction action) async {
    try {
      switch (action) {
        case SortAction.need:
          await glance.choose(e.key, Choice.need);
        case SortAction.want:
          await glance.choose(e.key, Choice.want);
        case SortAction.clear:
          await glance.choose(e.key, null);
        case SortAction.category:
          await _changeCategory(e);
        case SortAction.payment:
          final t = await database.tryGetTransactionFromPk(e.pk!);
          if (t == null || !mounted) return;
          await pushRoute(
              context,
              AddTransactionPage(
                  transaction: t,
                  routesToPopAfterDelete: RoutesToPopAfterDelete.One));
      }
    } catch (error) {
      debugPrint('Kerb payment: ${error.runtimeType}');
      openSnackbar(SnackbarMessage(
          title: 'That didn’t save', description: 'Try again.'));
    }
  }

  Future<void> _changeCategory(Entry e) async {
    final picked = await selectCategorySequence(
      context,
      selectedCategory: null,
      setSelectedCategory: (_) {},
      selectedSubCategory: null,
      setSelectedSubCategory: (_) {},
      selectedIncomeInitial: null,
    );
    final category = picked.main;
    // Closed the second list without picking: he changed his mind.
    if (category == null || picked.ignoredSubcategorySelection) return;
    await fixCategory(e, category.categoryPk, picked.sub?.categoryPk);
    openSnackbar(SnackbarMessage(
        title: 'Moved to ${category.name}',
        description: 'New payments to ${e.name} will go there too.',
        icon: Icons.category_rounded));
  }

  @override
  Widget build(BuildContext context) => widget.dashboard ? _home() : _list();

  Widget _settings({bool open = false}) => ValueListenableBuilder(
      valueListenable: monzoService.status,
      builder: (context, status, _) => SettingsList(
          facts: _facts ?? const SetupFacts(),
          bank: status.phase,
          open: open,
          onOpen: _open));

  Widget _list() => PageFramework(
        title: "Kerb",
        dragDownToDismiss: true,
        listWidgets: [
          if (_facts != null)
            KerbCard(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                child: _settings(open: true)),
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
        final Sorter? sorter = glance.sorter;
        final SetupFacts? facts = _facts;
        final SetupStep? step =
            facts == null ? null : nextSetupStep(facts, status.phase);
        // Nothing to show on these yet: the next step or "More" offers them.
        final bool showBills = savings.shortfall != null ||
            (savings.bills?.bills.isNotEmpty ?? false) ||
            (savings.forecast?.late.isNotEmpty ?? false);
        final bool showSavings = savings.loaded &&
            (savings.forecast != null || savings.goal.target != null);
        return RefreshIndicator(
          onRefresh: _update,
          color: c.action,
          backgroundColor: c.card,
          edgeOffset: MediaQuery.paddingOf(context).top + 56,
          child: PageFramework(
            title: "Kerb",
            expandedHeight: 56,
            backButton: false,
            // So it can be pulled even when everything fits on the screen.
            scrollPhysics: const AlwaysScrollableScrollPhysics(),
            // Lines the title up with the cards; the framework sets it further
            // in.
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
                kindOf: sorter?.kind,
                guessed: sorter?.guessed,
                nextStep: step == null
                    ? null
                    : NextStepCard(
                        step: step,
                        onOpen: () => _open(switch (step) {
                              SetupStep.payday => SettingsPage.payday,
                              SetupStep.bank => SettingsPage.bank,
                              SetupStep.bills => SettingsPage.bills,
                              SetupStep.applePay => SettingsPage.applePay,
                            }),
                        onSkip: () => _skip(step)),
                skippedBank: facts?.skipped.contains(SetupStep.bank) ?? false,
                billsShort: savings.shortfall != null,
                safeToSpend: const KerbHomeSummary(offerSetup: false),
                toCheck: paymentsToCheck,
                plans: [
                  if (food != null)
                    FoodRow(
                        food: food,
                        first: true,
                        onTap: () => pushRoute(context, const FoodPage())),
                  if (showSavings) const SavingsCard.row(),
                ],
                fund: savings.fund == null
                    ? const SizedBox.shrink()
                    : const KerbCardTheme(child: KerbFundCard()),
                bills: showBills
                    ? const KerbCardTheme(child: KerbBillsCard())
                    : const SizedBox.shrink(),
                settings: [_settings()],
                onEntry: _onEntry,
                onMerchant: _onMerchant,
                onReview: () => pushRoute(context, const ReviewPage()),
                onSort: () =>
                    pushRoute(context, const ReviewPage(sortFirst: true)),
                onSkipBank: () => _skip(SetupStep.bank),
                onConnect: () => pushRoute(context, const MonzoSettingsPage()),
                onUpdate: _update,
                onCheck: () => pushRoute(context, const MonzoSettingsPage()),
                onSeeAll: () => PageNavigationFramework.changePage(context, 1,
                    switchNavbar: true),
              ),
              // With PageFramework's own 15 this leaves 90 below the last row,
              // so the + button never hides it.
              const SizedBox(height: 75),
            ],
          ),
        );
      });
}
