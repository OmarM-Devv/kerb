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
    required bool hasEntries}) {
  if (data == null) return HomeStage.loading;
  switch (status.phase) {
    case MonzoPhase.notSetUp:
    case MonzoPhase.readyToConnect:
    case MonzoPhase.waitingForLogin:
    case MonzoPhase.waitingForApproval:
      // He may type payments in, or import statements, and never connect.
      return hasEntries ? HomeStage.ready : HomeStage.connect;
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
  if (s.phase == MonzoPhase.needsReconnect) return true;
  if (s.phase != MonzoPhase.connected) return false;
  final DateTime? last = s.lastSyncAt;
  return last == null || now.difference(last) > const Duration(hours: 24);
}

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
    this.billsShort = false,
    required this.safeToSpend,
    this.toCheck,
    required this.plans,
    required this.fund,
    required this.bills,
    required this.settings,
    this.onReview,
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

  /// The money runs out before the bills do, so they move up.
  final bool billsShort;

  final Widget safeToSpend, fund, bills;

  /// How many payments are waiting to be checked. The row under safe to spend
  /// hides at zero.
  final ValueListenable<int>? toCheck;

  /// Rows for the Plans card.
  final List<Widget> plans;
  final List<Widget> settings;
  final VoidCallback? onReview, onConnect, onUpdate, onCheck, onSeeAll;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: ask,
      builder: (context, _) {
        final List<Widget> cards = [
          ..._cards(context),
          KerbCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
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
    switch (
        homeStage(data: data, status: status, hasEntries: entries.isNotEmpty)) {
      case HomeStage.loading:
        return const [WaitingCard()];
      case HomeStage.importing:
        return const [WaitingCard(importing: true)];
      case HomeStage.connect:
        return [
          ConnectCard(
            finishing: status.phase == MonzoPhase.waitingForLogin ||
                status.phase == MonzoPhase.waitingForApproval,
            onConnect: onConnect,
            onImport: onReview,
          )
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
    final bool reconnect = status.phase == MonzoPhase.needsReconnect;
    final Merchant? asked = ask.showing(d.askAbout);
    final bool askFirst = asked != null && (ask.onTop || nothingSorted(d));
    final Widget? question = asked == null
        ? null
        : AskCard(merchant: asked, session: ask, onTop: askFirst);
    return [
      if (stale)
        StaleStrip(
            lastUpdated: status.lastSyncAt?.toLocal(),
            reconnect: reconnect,
            onTap: reconnect ? onConnect : onUpdate),
      WantsCard(
        data: d,
        // One fewer under the strip, so the + button doesn't cover safe to
        // spend.
        shown: stale ? 3 : 4,
        asking: asked != null && ask.answer == null,
        onReview: onReview,
      ),
      if (askFirst) question!,
      safe,
      if (toCheck != null) ToCheckRow(count: toCheck!, onTap: onCheck),
      if (billsShort) billsCard,
      if (!askFirst && question != null) question,
      if (kindOf != null && entries.isNotEmpty)
        RecentCard(
            entries: entries, kindOf: kindOf!, now: now, onSeeAll: onSeeAll),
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
