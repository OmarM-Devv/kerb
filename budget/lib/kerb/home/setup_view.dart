// Kerb: what's set up and what isn't. From that come the one next step on the
// home screen, and the short list of settings with what each is set to now.
// Plain widgets; KerbHubPage opens the pages.

import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/emergency/emergency.dart';
import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/kerb/shortcuts/tap_log.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';

/// Worth doing in this order.
enum SetupStep { payday, bank, bills, applePay }

class SetupFacts {
  const SetupFacts({
    this.payday,
    this.foodLimit = defaultFoodLimit,
    this.goal,
    this.fund,
    this.bills = 0,
    this.caps = 0,
    this.applePay = false,
    this.skipped = const {},
  });

  final PaydaySettings? payday;
  final int foodLimit;

  /// Savings goal and emergency fund target, in pence.
  final int? goal, fund;
  final int bills, caps;

  /// An Apple Pay tap has been logged.
  final bool applePay;
  final Set<SetupStep> skipped;

  static const String skippedKey = 'setup.skipped';

  static Future<SetupFacts> load(KerbStore store, DateTime now) async {
    final Targets targets =
        Targets.fromJson(await store.getJson(Targets.key));
    final Map<String, dynamic> skipped =
        await store.getJson(skippedKey) ?? const {};
    return SetupFacts(
      payday: (await PaydayStore(store).load())?.settled(now),
      foodLimit: targets.food,
      goal: targets.goal,
      fund: (await FundSettings.load(store))?.target,
      bills: (await BillsStore(store).load()).length,
      caps: (await CapsStore(store).loadCaps()).length,
      applePay: (await TapLog.load(store)).isNotEmpty,
      skipped: {
        for (final SetupStep s in SetupStep.values)
          if (skipped[s.name] == true) s
      },
    );
  }

  /// For good: it never comes back by itself.
  static Future<void> skip(KerbStore store, SetupStep step) async =>
      store.setJson(
          skippedKey, {...?await store.getJson(skippedKey), step.name: true});

  bool get hasPayday => payday?.isConfigured ?? false;
}

/// The most useful thing not yet set up nor skipped. Null when there's none.
SetupStep? nextSetupStep(SetupFacts f, MonzoPhase bank) {
  bool done(SetupStep s) => switch (s) {
        SetupStep.payday => f.hasPayday,
        SetupStep.bank => bank == MonzoPhase.connected ||
            bank == MonzoPhase.syncing ||
            bank == MonzoPhase.needsReconnect,
        SetupStep.bills => f.bills > 0,
        SetupStep.applePay => f.applePay,
      };
  return SetupStep.values
      .where((s) => !f.skipped.contains(s) && !done(s))
      .firstOrNull;
}

class NextStepCard extends StatelessWidget {
  const NextStepCard(
      {super.key, required this.step, this.onOpen, this.onSkip});
  final SetupStep step;
  final VoidCallback? onOpen, onSkip;

  static const Map<SetupStep, ({String title, String why, String button})>
      _words = {
    SetupStep.payday: (
      title: 'When do you get paid?',
      why: 'Add your payday and usual pay to see what’s safe to spend each '
          'day.',
      button: 'Set payday',
    ),
    SetupStep.bank: (
      title: 'Stop typing payments in',
      why: 'Connect Monzo and they arrive by themselves. Kerb can’t move '
          'your money.',
      button: 'Connect',
    ),
    SetupStep.bills: (
      title: 'Add your rent and bills',
      why: 'Kerb keeps that money out of safe to spend until they’re paid.',
      button: 'Add bills',
    ),
    SetupStep.applePay: (
      title: 'See what’s left as you pay',
      why: 'Kerb can log each Apple Pay tap and tell you what’s still safe '
          'to spend.',
      button: 'Show me how',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    final words = _words[step]!;
    final List<Widget> buttons = [
      KerbButton(words.button, color: c.action, ink: c.onAction, onTap: onOpen),
      KerbButton('Skip',
          color: Colors.transparent, ink: c.actionInk, onTap: onSkip),
    ];
    return KerbCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KerbHeading(words.title),
          const SizedBox(height: 2),
          KerbText(words.why, 15, 20, color: c.ink2),
          const SizedBox(height: 12),
          if (kerbLargeText(context))
            ...buttons
          else
            Wrap(spacing: 8, runSpacing: 4, children: buttons),
        ],
      ),
    );
  }
}

/// A page the settings list opens.
enum SettingsPage { payday, food, bills, bank, review, caps, applePay, goal, fund }

String paydayText(PaydaySettings? s) {
  if (s == null || !s.isConfigured) return 'Not set';
  if (s.rule == PaydayRule.lastWorkingDay) return 'Last working day';
  if (s.rule == PaydayRule.fourWeekly) return 'Every 4 weeks';
  final int d = s.dayOfMonth;
  final String th = d >= 11 && d <= 13
      ? 'th'
      : switch (d % 10) { 1 => 'st', 2 => 'nd', 3 => 'rd', _ => 'th' };
  return 'The $d$th';
}

String bankText(MonzoPhase phase) => switch (phase) {
      MonzoPhase.connected || MonzoPhase.syncing => 'Connected',
      MonzoPhase.needsReconnect => 'Login expired',
      MonzoPhase.waitingForLogin ||
      MonzoPhase.waitingForApproval =>
        'Not finished',
      MonzoPhase.notSetUp || MonzoPhase.readyToConnect => 'Not connected',
    };

/// The settings that matter, with what they're set to. The optional ones are
/// folded away under "More".
class SettingsList extends StatefulWidget {
  const SettingsList(
      {super.key,
      required this.facts,
      required this.bank,
      required this.onOpen,
      this.open = false});

  final SetupFacts facts;
  final MonzoPhase bank;
  final ValueChanged<SettingsPage> onOpen;

  /// Start with "More" unfolded.
  final bool open;

  @override
  State<SettingsList> createState() => _SettingsListState();
}

class _SettingsListState extends State<SettingsList> {
  late bool _more = widget.open;

  @override
  Widget build(BuildContext context) {
    final SetupFacts f = widget.facts;
    String pounds(int pence) => formatGbpCompact(pence / 100);
    Widget row(SettingsPage page, String title, String why, String? value,
            {bool first = false}) =>
        KerbPlanRow(
            key: ValueKey(page),
            title: title,
            detail: why,
            value: value,
            first: first,
            onTap: () => widget.onOpen(page));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row(SettingsPage.payday, 'Payday',
            'Spreads your pay until the next one', paydayText(f.payday),
            first: true),
        row(SettingsPage.food, 'Eating out limit',
            'Warns you before you go over',
            '${pounds(f.foodLimit)} a week'),
        row(SettingsPage.bills, 'Rent and bills',
            'Kept out of safe to spend until paid',
            f.bills == 0 ? 'None added' : '${f.bills} added'),
        row(SettingsPage.bank, 'Monzo', 'Brings your payments in by itself',
            bankText(widget.bank)),
        _MoreRow(
            open: _more, onTap: () => setState(() => _more = !_more)),
        if (_more) ...[
          row(SettingsPage.review, 'Your last 12 months',
              'Where it went, subscriptions, and statement import', null),
          row(SettingsPage.applePay, 'Apple Pay',
              'Says what’s left as you pay',
              f.applePay ? 'On' : 'Not set up'),
          row(SettingsPage.caps, 'Other spending limits',
              'For a category, like clothes',
              f.caps == 0 ? 'None' : '${f.caps} set'),
          row(SettingsPage.goal, 'Savings goal',
              'What to put away, and how far off it is',
              f.goal == null ? 'Not set' : pounds(f.goal!)),
          row(SettingsPage.fund, 'Emergency fund',
              'Cash for when things go wrong',
              f.fund == null ? 'Not set' : pounds(f.fund!)),
        ],
      ],
    );
  }
}

class _MoreRow extends StatelessWidget {
  const _MoreRow({required this.open, required this.onTap});
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    return MergeSemantics(
      child: Semantics(
        button: true,
        expanded: open,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            decoration:
                BoxDecoration(border: Border(top: BorderSide(color: c.line))),
            child: Row(children: [
              Expanded(
                  child: KerbText(open ? 'Less' : 'More', 15, 20,
                      bold: true, color: c.actionInk)),
              Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                  size: 20, color: c.ink2),
            ]),
          ),
        ),
      ),
    );
  }
}
