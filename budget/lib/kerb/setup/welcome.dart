// Kerb: the first screen he ever sees, and the two small forms for the food
// out limit and the savings goal.
//
// First run is one screen on purpose. Everything has a sensible default, and
// the home screen offers what's left to set up, one step at a time, so there
// is nothing to lose by closing Kerb halfway.

import 'package:budget/database/initializeDefaultDatabase.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/struct/settings.dart';
import 'package:flutter/material.dart';

class KerbWelcome extends StatelessWidget {
  const KerbWelcome({super.key, this.edit = false, this.goalOnly = false});

  /// Change the eating out limit, or with [goalOnly] the savings goal.
  final bool edit, goalOnly;

  @override
  Widget build(BuildContext context) =>
      edit ? TargetsForm(goal: goalOnly) : const FirstRun();
}

class FirstRun extends StatefulWidget {
  const FirstRun({super.key, this.prepare, this.finish});

  /// Create the default categories, and open the app. Tests replace them.
  final Future<void> Function()? prepare, finish;

  @override
  State<FirstRun> createState() => _FirstRunState();
}

class _FirstRunState extends State<FirstRun> {
  bool _busy = false, _failed = false;

  Future<void> _open() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await (widget.prepare ?? initializeDefaultDatabase)();
      final KerbStore store = KerbStore.instance;
      if (await store.getString('started') == null) {
        await store.setString('started', DateTime.now().toIso8601String());
      }
      await (widget.finish ??
          () => updateSettings('hasOnboarded', true,
              pagesNeedingRefresh: [], updateGlobalState: true))();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    Widget point(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: theme.textTheme.bodyLarge)),
        ]));
    return Scaffold(
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(24), children: [
      const SizedBox(height: 48),
      const Align(
          alignment: AlignmentDirectional.centerStart,
          child: Image(
              image: AssetImage('assets/icon/icon-small.png'),
              height: 72,
              semanticLabel: 'Kerb')),
      const SizedBox(height: 24),
      Text('Welcome to Kerb', style: theme.textTheme.headlineMedium),
      const SizedBox(height: 24),
      point(Icons.payments_outlined, 'What’s safe to spend each day'),
      point(Icons.restaurant, 'How much goes on eating out and other wants'),
      point(Icons.savings_outlined, 'What you could save instead'),
      Text(
          'Nothing to fill in now. Kerb will suggest one thing at a time, and '
          'you can skip any of it.',
          style: theme.textTheme.bodyLarge
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      const SizedBox(height: 24),
      if (_failed)
        Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('Kerb couldn’t get ready. Try again.',
                style: TextStyle(color: theme.colorScheme.error))),
      FilledButton(
          onPressed: _busy ? null : _open, child: const Text('Open Kerb')),
    ])));
  }
}

class TargetsForm extends StatefulWidget {
  const TargetsForm({super.key, this.goal = false});

  /// The savings goal rather than the eating out limit.
  final bool goal;

  @override
  State<TargetsForm> createState() => _TargetsFormState();
}

class _TargetsFormState extends State<TargetsForm> {
  final _amount = TextEditingController(), _other = TextEditingController();
  Targets? _saved;
  DateTime? _by;
  int _day = DateTime.sunday;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _amount.dispose();
    _other.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final Targets t =
          Targets.fromJson(await KerbStore.instance.getJson(Targets.key));
      if (!mounted) return;
      String pounds(int? pence) =>
          pence == null ? '' : (pence / 100).toStringAsFixed(2);
      _amount.text = pounds(widget.goal ? t.goal : t.food);
      _other.text = pounds(t.other == 0 ? null : t.other);
      setState(() {
        _saved = t;
        _by = t.by;
        _day = t.day;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load this. Try again.');
    }
  }

  Future<void> _save() async {
    final Targets t = _saved!;
    final int? amount = targetPence(_amount.text);
    final bool noAmount = _amount.text.trim().isEmpty;
    final int? other =
        _other.text.trim().isEmpty ? 0 : targetPence(_other.text);
    final bool ok = widget.goal
        ? (noAmount || (amount ?? 0) > 0) && other != null
        : amount != null;
    if (!ok) {
      setState(() => _error = 'Enter pounds, such as 25 or 25.50.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final Targets next = widget.goal
          ? Targets(
              food: t.food,
              day: t.day,
              goal: amount,
              by: noAmount ? null : _by,
              other: other!)
          : Targets(
              food: amount!, day: _day, goal: t.goal, by: t.by, other: t.other);
      await KerbStore.instance.setJson(Targets.key, next.toJson());
      kerbBudgetSettingsChanged.value++;
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'That didn’t save. Try again.';
        });
      }
    }
  }

  Future<void> _pickDate() async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
        context: context,
        firstDate: DateUtils.dateOnly(now),
        lastDate: DateTime(now.year + 75, 12, 31),
        initialDate: _by != null && _by!.isAfter(now) ? _by : now);
    if (mounted && picked != null) setState(() => _by = picked);
  }

  Widget _money(TextEditingController controller, String label,
          {String? helper}) =>
      TextField(
          controller: controller,
          enabled: !_busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
              border: const OutlineInputBorder(),
              prefixText: '£ ',
              helperText: helper,
              helperMaxLines: 4,
              labelText: label));

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool goal = widget.goal;
    const SizedBox gap = SizedBox(height: 20);
    return Scaffold(
        appBar: AppBar(title: Text(goal ? 'Savings goal' : 'Eating out limit')),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(24), children: [
          Text(
              goal
                  ? 'Kerb shows how far off it is and what to put away.'
                  : 'Kerb warns you when takeaways, work lunches and coffees '
                      'get near this. £0 means a no-spend week.',
              style: theme.textTheme.bodyLarge),
          gap,
          if (_saved != null) ...[
            _money(_amount, goal ? 'Goal' : 'Limit each week',
                helper: goal ? 'Leave empty for no goal' : null),
            if (goal) ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(children: [
                  TextButton.icon(
                      icon: const Icon(Icons.calendar_month),
                      label: Text(_by == null
                          ? 'Add a target date (optional)'
                          : MaterialLocalizations.of(context)
                              .formatMediumDate(_by!)),
                      onPressed: _busy ? null : _pickDate),
                  if (_by != null)
                    TextButton(
                        onPressed: () => setState(() => _by = null),
                        child: const Text('Clear date')),
                ]),
              ),
              gap,
              _money(_other, 'Savings outside Monzo (optional)',
                  helper: 'The total now. Kerb adds your Monzo pots itself.'),
            ] else ...[
              gap,
              DropdownButtonFormField<int>(
                  value: _day,
                  decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Week starts on',
                      helperText: 'Kerb reminds you to meal prep that day'),
                  items: [
                    for (final (i, name) in weekdays.indexed)
                      DropdownMenuItem(value: i + 1, child: Text(name))
                  ],
                  onChanged: _busy ? null : (v) => _day = v ?? _day),
            ],
            gap,
          ],
          if (_error != null)
            Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!,
                    style: TextStyle(color: theme.colorScheme.error))),
          FilledButton(
              onPressed: _busy ? null : (_saved == null ? _load : _save),
              child: Text(_saved == null && _error != null ? 'Retry' : 'Save')),
        ])));
  }
}
