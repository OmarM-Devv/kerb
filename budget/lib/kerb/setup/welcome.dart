import 'package:budget/kerb/food/food.dart';
import 'package:budget/database/initializeDefaultDatabase.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_settings_page.dart';
import 'package:budget/kerb/payday/payday_settings_page.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/struct/settings.dart';
import 'package:flutter/material.dart';

class KerbWelcome extends StatefulWidget {
  const KerbWelcome({super.key, this.edit = false, this.goalOnly = false});
  final bool edit, goalOnly;
  @override
  State<KerbWelcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<KerbWelcome> {
  late int step = widget.goalOnly
      ? 4
      : widget.edit
          ? 3
          : 0;
  final food = TextEditingController();
  final other = TextEditingController();
  DateTime? by;
  final goal = TextEditingController();
  int day = DateTime.sunday;
  bool busy = true;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      if (!widget.edit) await initializeDefaultDatabase();
      final targets =
          Targets.fromJson(await KerbStore.instance.getJson(Targets.key));
      if (!mounted) return;
      by = targets.by;
      if (targets.other > 0)
        other.text = (targets.other / 100).toStringAsFixed(2);
      day = targets.day;
      food.text = (targets.food / 100).toStringAsFixed(2);
      if (targets.goal != null) {
        goal.text = (targets.goal! / 100).toStringAsFixed(2);
      }
      setState(() {
        busy = false;
        error = null;
      });
    } catch (_) {
      if (mounted) setState(() => error = 'Could not load setup. Try again.');
    }
  }

  @override
  void dispose() {
    food.dispose();
    other.dispose();
    goal.dispose();
    super.dispose();
  }

  Future<void> next({bool skip = false}) async {
    if (busy || error != null && step == 0) return;
    if (step == 4 &&
            other.text.trim().isNotEmpty &&
            targetPence(other.text) == null ||
        step >= 3 && targetPence(food.text) == null ||
        step == 4 &&
            goal.text.trim().isNotEmpty &&
            (targetPence(goal.text) ?? 0) == 0) {
      setState(() => error = 'Enter pounds with up to two decimal places.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (!skip && (step == 1 || step == 2)) {
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => step == 1
                ? const MonzoSettingsPage()
                : const PaydaySettingsPage()));
      }
      if (!mounted) return;
      if (step < 4) {
        setState(() {
          step++;
          busy = false;
        });
        return;
      }
      final store = KerbStore.instance;
      await store.setJson(
          Targets.key,
          Targets(
                  other: targetPence(other.text) ?? 0,
                  by: goal.text.trim().isEmpty ? null : by,
                  day: day,
                  food: targetPence(food.text)!,
                  goal: targetPence(goal.text))
              .toJson());
      if (await store.getString('started') == null) {
        await store.setString('started', DateTime.now().toIso8601String());
      }
      kerbBudgetSettingsChanged.value++;
      if (!mounted) return;
      if (widget.edit) {
        Navigator.of(context).pop();
      } else {
        await updateSettings('hasOnboarded', true,
            pagesNeedingRefresh: [], updateGlobalState: true);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Could not save setup. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
        appBar: AppBar(
            title: const Text('Kerb'),
            leading: !widget.goalOnly && step > (widget.edit ? 3 : 0)
                ? BackButton(
                    onPressed: busy
                        ? () {}
                        : () => setState(() {
                              step--;
                              error = null;
                            }))
                : null),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(24), children: [
          LinearProgressIndicator(
              value: widget.edit ? (step - 2) / 2 : (step + 1) / 5),
          const SizedBox(height: 48),
          if (step == 0)
            const Align(
                alignment: AlignmentDirectional.centerStart,
                child: Image(
                    image: AssetImage('assets/icon/icon-small.png'),
                    height: 72,
                    semanticLabel: 'Kerb'))
          else
            Icon(
                const [
                  Icons.savings_outlined,
                  Icons.account_balance,
                  Icons.calendar_today,
                  Icons.restaurant,
                  Icons.flag_outlined
                ][step],
                size: 64,
                color: theme.colorScheme.primary),
          const SizedBox(height: 24),
          Text(
              const [
                'Welcome to Kerb',
                'Connect Monzo',
                'Set your payday',
                'Weekly food out limit',
                'Savings goal'
              ][step],
              style: theme.textTheme.headlineMedium),
          const SizedBox(height: 12),
          Text(
              const [
                'Kerb tracks your spending, helps you cut takeaways and shows how much you can save.',
                'Import spending read-only. Approve in Monzo within five minutes to get your full history.',
                'Choose when you get paid and enter your expected pay.',
                'Include takeaways, work lunches and coffees. Set £0 for a no-spend week.',
                'Set a target to work towards, or leave this blank for now.'
              ][step],
              style: theme.textTheme.bodyLarge),
          const SizedBox(height: 24),
          if (step >= 3)
            TextField(
                key: ValueKey(step),
                controller: step == 3 ? food : goal,
                enabled: !busy,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    prefixText: '£ ',
                    labelText: step == 3 ? 'Weekly limit' : 'Goal (optional)')),
          if (step == 4) ...[
            Wrap(children: [
              TextButton.icon(
                  icon: const Icon(Icons.calendar_month),
                  label: Text(by == null
                      ? 'Add a target date (optional)'
                      : MaterialLocalizations.of(context)
                          .formatMediumDate(by!)),
                  onPressed: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                        context: context,
                        firstDate: DateUtils.dateOnly(now),
                        lastDate: DateTime(now.year + 75, 12, 31),
                        initialDate: by != null && by!.isAfter(now) ? by : now);
                    if (mounted && picked != null) setState(() => by = picked);
                  }),
              if (by != null)
                TextButton(
                    onPressed: () => setState(() => by = null),
                    child: const Text('Clear date')),
            ]),
            TextField(
                controller: other,
                enabled: !busy,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'Other savings',
                    prefixText: '£ ',
                    border: OutlineInputBorder())),
            const Text(
                'Mark money saved outside Monzo pots here. Enter the current total. Kerb adds active pots automatically.'),
          ],
          if (step == 3)
            DropdownButtonFormField<int>(
                value: day,
                decoration: const InputDecoration(
                    labelText: 'Meal prep day · week starts'),
                items: [
                  for (final (i, name) in weekdays.indexed)
                    DropdownMenuItem(value: i + 1, child: Text(name))
                ],
                onChanged: (v) => setState(() => day = v ?? day)),
          if (error != null)
            Text(error!, style: TextStyle(color: theme.colorScheme.error)),
          const SizedBox(height: 24),
          FilledButton(
              onPressed: busy ? (error == null ? null : load) : next,
              child: Text(busy && error != null
                  ? 'Retry'
                  : [
                      'Get started',
                      'Connect Monzo',
                      'Set up payday',
                      'Continue',
                      widget.edit ? 'Save' : 'Open Kerb'
                    ][step])),
          if (step == 1 || step == 2)
            TextButton(
                onPressed: busy ? null : () => next(skip: true),
                child: const Text('Skip for now')),
        ])));
  }
}
