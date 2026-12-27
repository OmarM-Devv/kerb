import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_settings_page.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/savings/savings_math.dart';
import 'package:budget/kerb/setup/welcome.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

String _money(int p) => formatGbpCompact(p / 100);
String _dates(DateRange period) =>
    '${formatShortDate(period.start)} – ${formatShortDate(period.lastDay)}';
void _open(BuildContext context, Widget page) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}

/// All of this period's planned savings has left the account.
bool _moved(PayPlan plan) => plan.savings > 0 && savings.moved >= plan.savings;

class SavingsCard extends StatelessWidget {
  const SavingsCard({super.key}) : _row = false;

  /// One line for the home screen's Plans card.
  const SavingsCard.row({super.key}) : _row = true;
  final bool _row;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: savings,
      builder: (context, _) {
        final plan = savings.forecast?.current;
        if (_row) {
          final goal = savings.goal;
          return KerbPlanRow(
              title: 'Savings',
              detail: plan != null
                  ? _moved(plan)
                      ? '${_money(plan.savings)} moved this period'
                      : '${_money(plan.savings)} planned this period'
                  : goal.target != null
                      ? '${_money(goal.saved)} of ${_money(goal.target!)} saved'
                      : 'Set a goal',
              onTap: () => _open(context, const SavingsPage()));
        }
        final today =
            plan != null && isSameDay(plan.period.start, DateTime.now());
        return Card(
            margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: InkWell(
                onTap: () => _open(context, const SavingsPage()),
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(children: [
                            Expanded(
                                child: Text(
                                    today
                                        ? 'Payday · see your report'
                                        : 'Savings & payday report',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium)),
                            const Icon(Icons.chevron_right)
                          ]),
                          if (plan != null)
                            Text(
                                'Planned savings this cycle  ${_money(plan.savings)}'),
                          if (savings.goal.target != null)
                            _Goal(savings.goal)
                          else
                            const Text('Set a goal and track your Monzo pots.'),
                        ]))));
      });
}

class _Goal extends StatelessWidget {
  const _Goal(this.goal);
  final GoalProgress goal;
  @override
  Widget build(BuildContext context) {
    final date = goal.by == null
        ? ''
        : ' by ${DateFormat('d MMM yyyy').format(goal.by!)}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 8),
      LinearProgressIndicator(
          value: goal.fraction,
          minHeight: 8,
          borderRadius: BorderRadius.circular(6)),
      const SizedBox(height: 6),
      Text('${_money(goal.saved)} of ${_money(goal.target!)}$date'),
      Text(goal.left == 0
          ? 'Goal reached'
          : '${_money(goal.left)} left to save'),
      if (goal.pots == null)
        Text(
            savings.loadingPots
                ? 'Updating pots…'
                : savings.potError
                    ? 'Pots unavailable · other savings only'
                    : 'Connect Monzo to include pots',
            style: Theme.of(context).textTheme.bodySmall),
    ]);
  }
}

class SavingsPage extends StatefulWidget {
  const SavingsPage({this.reminder, super.key});
  final String? reminder;
  @override
  State<SavingsPage> createState() => _SavingsPageState();
}

class _SavingsPageState extends State<SavingsPage> {
  PayPlan? original;
  @override
  void initState() {
    super.initState();
    if (widget.reminder != null) {
      savings.original(widget.reminder!).then((value) {
        if (mounted) setState(() => original = value);
      });
    }
  }

  Future<void> _openBank() async {
    // No account, amount, recipient or payment route is sent to the bank.
    try {
      if (await launchUrl(Uri.parse('monzo://'),
          mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Couldn’t launch Monzo. Open it from your Home Screen.')));
  }

  Widget _line(String label, int p) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 8),
        Text(_money(p))
      ]));

  Widget _working(PayPlan p) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_dates(p.period)),
        _line('Expected pay', p.income),
        _line('Bills', -p.bills),
        _line('Likely subscriptions', -p.subscriptions),
        _line('Additional reserve', -p.reserve),
        if (!p.hasHistory)
          const Text('Not enough history yet: Kerb needs one full pay cycle '
              'of transactions to know your everyday spending.')
        else
          _line(
              p.everyday >= p.caps
                  ? 'Everyday spending · average of last ${p.everydayCycles} '
                      'pay cycle${p.everydayCycles == 1 ? '' : 's'}'
                  : 'Category caps',
              -p.living),
        _line('Eating out · ${_money(p.weekly)} × ${p.period.lengthInDays}/7',
            -p.food),
        const Divider(),
        _line('Planned savings', p.savings),
        if (p.balance < 0)
          Text('Your plan exceeds expected income by ${_money(-p.balance)}.'),
      ]);

  Widget _report(CycleReport report) => Card(
      child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Last payday report',
                style: Theme.of(context).textTheme.titleLarge),
            Text(_dates(report.period)),
            if (!report.hasData)
              const Text(
                  'No payments recorded for that cycle. Import history in Review.')
            else ...[
              _line('Kept · money in less money out', report.kept),
              _line('Eating out · target ${_money(report.target)}', report.food),
              const Divider(),
              const Text('Top leaks · wants, waste and eating out'),
              if (report.leaks.isEmpty) const Text('None identified'),
              for (final m in report.leaks) _line(m.name, m.total),
            ],
            if (savings.goal.target != null) ...[
              const Divider(),
              const Text('Goal progress today'),
              _Goal(savings.goal)
            ],
          ])));

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Savings'), actions: [
        IconButton(
            tooltip: 'Refresh Monzo pots',
            icon: const Icon(Icons.refresh),
            onPressed: savings.refreshPots)
      ]),
      body: SafeArea(
          child: ListenableBuilder(
              listenable: savings,
              builder: (context, _) {
                final f = savings.forecast;
                final goal = savings.goal;
                final theme = Theme.of(context);
                if (!savings.loaded)
                  return const Center(child: CircularProgressIndicator());
                return ListView(padding: const EdgeInsets.all(16), children: [
                  if (original != null) ...[
                    Text('Your payday reminder',
                        style: theme.textTheme.titleLarge),
                    _working(original!),
                    const Text(
                        'This was the estimate at scheduling. Check your current plan before moving money.'),
                    const Divider(),
                  ],
                  if (f != null) ...[
                    Text('Save ${_money(f.current.savings)} this cycle',
                        style: theme.textTheme.headlineSmall),
                    if (_moved(f.current))
                      const Text('Done. It has left your Monzo balance.')
                    else ...[
                      if (savings.moved > 0)
                        Text('${_money(savings.moved)} moved, '
                            '${_money(f.current.savings - savings.moved)} to go'),
                      if (f.current.savings > 0 &&
                          (savings.fund?.left ?? 0) > 0)
                        Text(
                            'Goes to ${savingsDestination(f.current.savings - savings.moved, savings.fund!.left, formatGbpCompact)}'),
                    ],
                    Text('Next payday · ${formatShortDate(f.period.end)}'),
                    ExpansionTile(
                        title: const Text('How it adds up'),
                        tilePadding: EdgeInsets.zero,
                        children: [
                          _working(f.current),
                          _line('Bills and subscriptions still reserved',
                              f.billsHeld),
                          const Text(
                              'Kerb uses the higher of last cycle’s bills and bills paid so far, plus recent monthly charges counted once. The bills you listed are added, and one Kerb also spotted is counted once. A monthly payment that doesn’t arrive stays held back until it does, or you say on the Bills page that it has stopped. Caps are additional. Weekly limits scale with cycle length.'),
                          const Text(
                              'Your daily amount excludes planned savings, unpaid bills and your additional reserve. Planned savings stay held back from your balance until Kerb sees them move to a pot or one of your own accounts.')
                        ]),
                    if (savings.notificationError)
                      const Text(
                          'Couldn’t schedule reminders. Check notification permissions.'),
                    const Text(
                        'Check your actual pay and any missing bills. Move money yourself in Monzo.'),
                    FilledButton.icon(
                        onPressed: _openBank,
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Open Monzo')),
                    _report(f.report),
                    ExpansionTile(
                        title: const Text('Next payday estimate'),
                        children: [_working(f.upcoming(1).first)]),
                  ] else
                    const Text(
                        'Set your payday and expected pay to get a savings plan.'),
                  TextButton(
                      onPressed: () =>
                          _open(context, const PaydaySettingsPage()),
                      child: const Text('Payday settings')),
                  Text('Savings goal', style: theme.textTheme.titleLarge),
                  if (goal.target != null && f == null) _Goal(goal),
                  if (goal.pots != null) _line('Active Monzo pots', goal.pots!),
                  _line('Other savings', goal.other),
                  OutlinedButton(
                      onPressed: () => _open(context,
                          const KerbWelcome(edit: true, goalOnly: true)),
                      child: const Text('Edit goal & mark other savings')),
                ]);
              })));
}
