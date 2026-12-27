// Kerb: which cards the home screen shows, and in what order. Plain widgets,
// so every state is tested without a database; KerbHubPage feeds it.

import 'package:budget/kerb/glance/glance_model.dart';
import 'package:budget/kerb/home/ask_card_view.dart';
import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/home/recent_view.dart';
import 'package:budget/kerb/home/wants_card_view.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

enum HomeStage { loading, connect, importing, ready }

HomeStage homeStage(
    {required GlanceData? data,
    required MonzoStatus status,
    required bool hasEntries,
    bool skippedBank = false}) {
  if (data == null) return HomeStage.loading;
  switch (status.phase) {
    case MonzoPhase.notSetUp:
    case MonzoPhase.readyToConnect:
    case MonzoPhase.waitingForLogin:
    case MonzoPhase.waitingForApproval:
      // He may type payments in, or import statements, and never connect.
      return hasEntries || skippedBank ? HomeStage.ready : HomeStage.connect;
    case MonzoPhase.syncing:
      return status.lastSyncAt == null ? HomeStage.importing : HomeStage.ready;
    case MonzoPhase.connected:
    case MonzoPhase.needsReconnect:
      return HomeStage.ready;
  }
}

/// Payments are missing: the bank must be connected again, or the last sync
/// is over a day old (or never finished).
bool homeIsStale(MonzoStatus s, DateTime now) {
  final DateTime? last = s.lastSyncAt;
  final bool old =
      last == null || now.difference(last) > const Duration(hours: 24);
  return switch (s.phase) {
    MonzoPhase.needsReconnect => true,
    MonzoPhase.connected => old,
    // He started to reconnect and didn't finish.
    _ when _connecting(s) => last != null && old,
    _ => false,
  };
}

bool _connecting(MonzoStatus s) =>
    s.phase == MonzoPhase.waitingForLogin ||
    s.phase == MonzoPhase.waitingForApproval;

/// The small note in the app bar: "Updated 09:14". Null for nothing.
String? homeUpdatedText(MonzoStatus s, DateTime now) {
  if (s.phase == MonzoPhase.syncing) return 'Updating';
  final DateTime? last = s.lastSyncAt?.toLocal();
  if (last == null || homeIsStale(s, now)) return null;
  if (!isSameDay(last, now)) return 'Updated ${formatShortDate(last)}';
  String two(int n) => n.toString().padLeft(2, '0');
  return 'Updated ${two(last.hour)}:${two(last.minute)}';
}

class KerbHomeView extends StatelessWidget {
  const KerbHomeView({
    super.key,
    required this.data,
    required this.status,
    required this.entries,
    required this.now,
    required this.ask,
    this.kindOf,
    this.guessed,
    this.nextStep,
    this.skippedBank = false,
    this.billsShort = false,
    required this.safeToSpend,
    this.toCheck,
    required this.plans,
    required this.fund,
    required this.bills,
    required this.settings,
    this.onEntry,
    this.onMerchant,
    this.onReview,
    this.onSort,
    this.onSkipBank,
    this.onConnect,
    this.onUpdate,
    this.onCheck,
    this.onSeeAll,
  });

  /// Null until the figures are first worked out.
  final GlanceData? data;
  final MonzoStatus status;
  final List<Entry> entries;
  final DateTime now;
  final AskSession ask;

  /// Null until the saved answers are loaded; Recent waits for them.
  final Choice? Function(Entry)? kindOf;
  final bool Function(Entry)? guessed;

  /// The one thing left to set up that's worth most, if any. The need-or-want
  /// question waits until it's done or skipped.
  final Widget? nextStep;

  /// He chose to add payments himself.
  final bool skippedBank;

  /// The money runs out before the bills do, so they move up.
  final bool billsShort;

  final Widget safeToSpend, fund, bills;

  /// How many payments are waiting to be checked. The row under safe to spend
  /// hides at zero.
  final ValueListenable<int>? toCheck;

  /// Rows for the Plans card.
  final List<Widget> plans;
  final List<Widget> settings;
  final ValueChanged<Entry>? onEntry;
  final ValueChanged<Merchant>? onMerchant;
  final VoidCallback? onReview, onSort, onSkipBank;
  final VoidCallback? onConnect, onUpdate, onCheck, onSeeAll;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: ask,
      builder: (context, _) {
        final List<Widget> cards = [
          ..._cards(context),
          KerbCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(children: settings),
          ),
        ];
        // No gap above the first card.
        return Transform.translate(
          offset: const Offset(0, -6),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch, children: cards),
        );
      });

  List<Widget> _cards(BuildContext context) {
    switch (homeStage(
        data: data,
        status: status,
        hasEntries: entries.isNotEmpty,
        skippedBank: skippedBank)) {
      case HomeStage.loading:
        return const [WaitingCard()];
      case HomeStage.importing:
        return const [WaitingCard(importing: true)];
      case HomeStage.connect:
        return [
          ConnectCard(
            finishing: _connecting(status),
            onConnect: onConnect,
            onImport: onReview,
            onSkip: onSkipBank,
          ),
        ];
      case HomeStage.ready:
        break;
    }
    final GlanceData d = data!;
    // Keyed, so they keep their state when a card appears above them.
    final Widget safe =
        KeyedSubtree(key: const ValueKey('safe'), child: safeToSpend);
    final Widget billsCard =
        KeyedSubtree(key: const ValueKey('bills'), child: bills);
    final bool stale = homeIsStale(status, now);
    final bool finish = _connecting(status);
    final bool reconnect = finish || status.phase == MonzoPhase.needsReconnect;
    // An answer already given stays, so Undo doesn't vanish.
    final Merchant? asked = nextStep != null && ask.answer == null
        ? null
        : ask.showing(d.askAbout);
    final bool askFirst = asked != null && (ask.onTop || nothingSorted(d));
    final Widget? question = asked == null
        ? null
        : AskCard(merchant: asked, session: ask, onTop: askFirst);
    return [
      if (stale)
        StaleStrip(
            lastUpdated: status.lastSyncAt?.toLocal(),
            button: finish
                ? 'Finish'
                : reconnect
                    ? 'Reconnect'
                    : 'Update now',
            onTap: reconnect ? onConnect : onUpdate),
      WantsCard(
        data: d,
        // One fewer under the strip, so the + button doesn't cover safe to
        // spend.
        shown: stale ? 3 : 4,
        asking: asked != null && ask.answer == null,
        onMerchant: onMerchant,
        onSort: onSort,
        onReview: onReview,
      ),
      if (askFirst) question!,
      safe,
      if (toCheck != null) ToCheckRow(count: toCheck!, onTap: onCheck),
      if (billsShort) billsCard,
      if (nextStep != null) nextStep!,
      if (!askFirst && question != null) question,
      if (kindOf != null && entries.isNotEmpty)
        RecentCard(
            entries: entries,
            kindOf: kindOf!,
            guessed: guessed,
            now: now,
            onTap: onEntry,
            onSeeAll: onSeeAll),
      if (plans.isNotEmpty)
        KerbCard(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [const KerbHeading('Plans'), ...plans]),
        ),
      fund,
      if (!billsShort) billsCard,
    ];
  }
}

/// "2 payments to check", or nothing at all when there are none.
class ToCheckRow extends StatelessWidget {
  const ToCheckRow({super.key, required this.count, this.onTap});
  final ValueListenable<int> count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: count,
      builder: (context, n, _) => n <= 0
          ? const SizedBox.shrink()
          : KerbCard(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: KerbPlanRow(
                  title: '${paymentCount(n)} to check',
                  first: true,
                  onTap: onTap)));
}

/// Makes the bills and emergency fund cards, which other features own, look
/// like the rest of the page.
class KerbCardTheme extends StatelessWidget {
  const KerbCardTheme({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
      data: Theme.of(context).copyWith(
          cardTheme: CardTheme(
              color: KerbColors.of(context).card,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20)))),
      child: child);
}
