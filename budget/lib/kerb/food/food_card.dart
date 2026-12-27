import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/notifications_off.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/food/food_app.dart';
import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/kerb/setup/welcome.dart';
import 'package:flutter/material.dart';

String _money(int pence) => formatGbpCompact(pence / 100);

/// The home screen's row: this week's eating out. The rest is on [FoodPage].
class FoodRow extends StatelessWidget {
  const FoodRow({super.key, required this.food, this.first = false, this.onTap});
  final FoodWeek food;
  final bool first;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final int over = food.spent - food.limit;
    final String resets = 'Resets ${weekdays[food.day - 1]}';
    return KerbPlanRow(
        title: 'Eating out this week',
        detail: over > 0 ? '${_money(over)} over · $resets' : resets,
        value: '${_money(food.spent)} of ${_money(food.limit)}',
        alert: over > 0,
        first: first,
        onTap: onTap);
  }
}

class FoodPage extends StatelessWidget {
  const FoodPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Eating out this week')),
      body: const SafeArea(
          child: SingleChildScrollView(
              child: Column(children: [NotificationsOffNote(), FoodCard()]))));
}

class FoodCard extends StatelessWidget {
  const FoodCard({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: foodState,
      builder: (context, state, _) {
        if (state == null) return const LinearProgressIndicator();
        final food = state.food, prep = state.prep;
        final theme = Theme.of(context);
        final color = switch (food.status.state) {
          CapState.ok => theme.colorScheme.primary,
          CapState.warning => Colors.amber.shade700,
          CapState.over => theme.colorScheme.error
        };
        final left = food.limit - food.spent;
        return Card(
            margin: const EdgeInsets.all(14),
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Eating out this week',
                          style: theme.textTheme.titleMedium),
                      Text('${_money(food.spent)} of ${_money(food.limit)}',
                          style: theme.textTheme.headlineMedium),
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                          value: food.limit == 0
                              ? (food.spent > 0 ? 1 : 0)
                              : food.status.fraction.clamp(0, 1),
                          color: color,
                          minHeight: 9,
                          borderRadius: BorderRadius.circular(8)),
                      const SizedBox(height: 10),
                      Text(
                          '${_money(left.abs())} ${left < 0 ? 'over' : 'left'} · Resets ${weekdays[food.day - 1]}'),
                      Text('Weeks within limit in a row: ${food.streak}'),
                      Text(
                          'Kept vs your old average: ${_money(food.kept)} this month'),
                      Text(
                          '${_money(food.baseline)} ${food.hasHistory ? 'pre-Kerb monthly average' : 'estimated monthly average until you import history'}',
                          style: theme.textTheme.bodySmall),
                      const Divider(),
                      Text(
                          'Meal prep ${_money(prep.pence)} vs eating out ${_money(food.spent)}'),
                      if (prep.meals > 0)
                        Text(
                            '${_money(prep.perMeal)} per meal · ${prep.meals} meals'),
                      if (food.visits > 0)
                        Text(
                            '${_money((food.spent / food.visits).round())} per visit'),
                      Wrap(spacing: 4, children: [
                        FilledButton.tonal(
                            onPressed: () async {
                              final result = await showDialog<Prep>(
                                  context: context,
                                  builder: (_) => _LogPrep(prep));
                              if (result == null) return;
                              await KerbStore.instance.setJson(
                                  'prep.${food.week.key}', result.toJson());
                              await foodMonitor.refresh();
                            },
                            child: const Text('Log meal prep')),
                        TextButton(
                            onPressed: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                    builder: (_) =>
                                        const KerbWelcome(edit: true))),
                            child: const Text('Limit & day')),
                      ]),
                      Text('Tag more merchants in Review.',
                          style: theme.textTheme.bodySmall),
                    ])));
      });
}

class _LogPrep extends StatefulWidget {
  const _LogPrep(this.prep);
  final Prep prep;
  @override
  State<_LogPrep> createState() => _LogState();
}

class _LogState extends State<_LogPrep> {
  final key = GlobalKey<FormState>();
  late String cost = widget.prep.meals == 0
      ? ''
      : (widget.prep.pence / 100).toStringAsFixed(2);
  late String count =
      widget.prep.meals == 0 ? '' : widget.prep.meals.toString();
  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Log meal prep'),
          scrollable: true,
          content: Form(
              key: key,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text(
                    'Enter the total for this week. This comparison won’t add a second grocery payment.'),
                TextFormField(
                    initialValue: cost,
                    decoration:
                        const InputDecoration(labelText: 'Groceries (£)'),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (v) => cost = v,
                    validator: (v) =>
                        targetPence(v ?? '') == null ? 'Enter the cost' : null),
                TextFormField(
                    initialValue: count,
                    decoration:
                        const InputDecoration(labelText: 'Meals prepared'),
                    keyboardType: TextInputType.number,
                    onChanged: (v) => count = v,
                    validator: (v) => (int.tryParse(v ?? '') ?? 0) <= 0
                        ? 'Enter a meal count'
                        : null)
              ])),
          actions: [
            if (widget.prep.meals > 0)
              TextButton(
                  onPressed: () => Navigator.pop(context, const Prep(0, 0)),
                  child: const Text('Clear')),
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () {
                  if (key.currentState!.validate())
                    Navigator.pop(
                        context, Prep(targetPence(cost)!, int.parse(count)));
                },
                child: const Text('Save'))
          ]);
}
