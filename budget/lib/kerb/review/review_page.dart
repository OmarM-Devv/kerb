import 'dart:convert';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/food/food_app.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/glance/glance_math.dart';
import 'package:budget/kerb/home/kerb_amount.dart' show paymentCount;
import 'package:budget/kerb/home/recent_view.dart' show kindWord;
import 'dart:math' as math;
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/review/data.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/review/statement.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

String gbp(int amount) => formatGbpCompact(amount / 100);

class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key, this.sortFirst = false});

  /// Opened to sort merchants, so they come before the year's figures.
  final bool sortFirst;

  @override
  State<ReviewPage> createState() => _ReviewState();
}

class _ReviewState extends State<ReviewPage> {
  final store = KerbStore.instance;
  FoodRules rules = FoodRules({});
  List<Entry> data = [];
  Map<String, dynamic> choices = {}, renew = {};
  String? message;
  bool busy = true;

  /// How Kerb sorts each payment, and the merchants in the order they had
  /// when the page opened, so answering one doesn't move the others.
  Sorter? sorter;
  List<String> order = [];
  DateTime now = DateTime.now();

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      now = DateTime.now();
      data = await readEntries(DateTime(now.year, now.month - 11), now);
      rules = await loadRules();
      choices = await store.getJson(choicesKey) ?? {};
      renew = await store.getJson(renewKey) ?? {};
      // Reads [choices] live, so an answer shows at once.
      final Sorter sorted = sorter =
          Sorter(data, choices, rules, bills: await BillsStore().load());
      final ranked = rank(data).where((m) => m.key.isNotEmpty);
      order = [
        for (final m in ranked)
          if (sorted.merchantKind(m) == null) m.key,
        for (final m in ranked)
          if (sorted.merchantKind(m) != null) m.key,
      ];
    } catch (_) {
      message = 'Could not load your ledger. Please retry.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pickStatement() async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final pick = await FilePicker.platform.pickFiles(
          type: FileType.custom, allowedExtensions: ['csv'], withData: true);
      if (pick == null) return;
      final rows = parseStatement(utf8.decode(pick.files.single.bytes!));
      if (!mounted) return;
      final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                  title: Text('Review ${rows.length} statement rows?'),
                  content: const Text(
                      'Add new payments to the local Monzo account. Use a personal GBP export. Check for transfers between your own accounts afterwards.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(c),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('Import'))
                  ]));
      if (ok != true) return;
      final r = await monzoService.importStatement(rows);
      foodMonitor.changed();
      message =
          '${r.inserted} added · ${r.linked} matched · ${r.skipped} skipped';
    } on FormatException {
      message =
          'Check the file is a GBP Monzo CSV with dates, times and transaction IDs.';
    } catch (_) {
      message = 'Import interrupted. Wait for any sync to finish and retry.';
    } finally {
      if (mounted) await load();
    }
  }

  void details(String title, Iterable<Entry> rows) {
    final items = rows.toList();
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
            appBar: AppBar(title: Text(title)),
            body: ListView.builder(
                itemCount: items.length,
                itemBuilder: (_, i) => ListTile(
                    title: Text(items[i].name),
                    subtitle: Text(DateFormat('EEE d MMM yyyy · HH:mm')
                        .format(items[i].when)),
                    trailing: Text(gbp(items[i].spent)))))));
  }

  Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Text(text, style: Theme.of(context).textTheme.titleLarge));

  Widget merchantRow(Merchant m) => ListTile(
      title: Text(m.name),
      subtitle: Text(
          '${paymentCount(m.visits.length)} · ${gbp(m.average)} average'),
      trailing: Text(gbp(m.total)),
      onTap: () => details(m.name, m.visits));

  Widget classify(Merchant m) => Card(
      child: Padding(
          padding: const EdgeInsets.all(12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${m.name} · ${gbp(m.total)}',
                style: Theme.of(context).textTheme.titleMedium),
            if (sorter?.guessed(m.visits.first) ?? false)
              Text(kindWord(sorter!.merchantKind(m), guessed: true),
                  style: Theme.of(context).textTheme.bodySmall),
            Wrap(spacing: 6, children: [
              FilterChip(
                  label: const Text('Tag eating out'),
                  selected: rules.tags.contains(m.key),
                  onSelected: (on) async {
                    setState(() {
                      if (on) {
                        rules.tags.add(m.key);
                      } else {
                        rules.tags.remove(m.key);
                      }
                    });
                    await store.setJson(foodTagsKey,
                        {for (final name in rules.tags) name: true});
                    foodMonitor.changed();
                  }),
              for (final c in Choice.values)
                ChoiceChip(
                    label: Text(c.name[0].toUpperCase() + c.name.substring(1)),
                    selected: choices[m.key] == c.name,
                    onSelected: (on) async {
                      setState(() {
                        if (on) {
                          choices[m.key] = c.name;
                        } else {
                          choices.remove(m.key);
                        }
                      });
                      await store.setJson(choicesKey, choices);
                      foodMonitor.changed();
                    })
            ])
          ])));

  List<Widget> sorting(YearReview review) {
    final byKey = {for (final m in review.merchants) m.key: m};
    return [
      heading('Need, want or waste?'),
      const Text(
          'Kerb sorts most of these itself, so only change what looks wrong. '
          'Your choice covers past and future payments to the same place. '
          'Tap again to clear.'),
      for (final key in order)
        if (byKey[key] case final Merchant m) classify(m),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final review =
        YearReview(data, now, choices: choices, isFood: rules.matches);
    final categories = review.categories.keys.toList()
      ..sort((a, b) => review.categories[b]!.compareTo(review.categories[a]!));
    final colors = {
      for (final (i, name) in categories.indexed)
        name: HSLColor.fromAHSL(1, (175 + i * 137.5) % 360, .58, .48).toColor()
    };
    final subscriptions =
        review.merchants.where((m) => m.subscription.isNotEmpty);
    final months = review.months;
    final biggest =
        months.fold<int>(1, (n, m) => math.max(n, math.max(m.income, m.out)));
    final theme = Theme.of(context);
    final ink = theme.colorScheme.primary;
    final food = review.annualFood;
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return Scaffold(
        appBar: AppBar(title: const Text('Review'), actions: [
          IconButton(
              tooltip: 'Refresh',
              onPressed: busy
                  ? null
                  : () {
                      setState(() => busy = true);
                      load();
                    },
              icon: const Icon(Icons.refresh))
        ]),
        body: SafeArea(
            child: busy
                ? const Center(child: CircularProgressIndicator())
                : ListView(padding: const EdgeInsets.all(16), children: [
                    Text(
                        '${DateFormat('MMM yyyy').format(months.first.start)} – today · GBP',
                        style: theme.textTheme.titleMedium),
                    OutlinedButton.icon(
                        onPressed: pickStatement,
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('Import Monzo CSV')),
                    if (message != null) Text(message!),
                    if (data.isEmpty)
                      const Text(
                          'Connect Monzo or export a CSV from Statements in Monzo, then import it here.'),
                    if (data.isNotEmpty) ...[
                      if (widget.sortFirst) ...sorting(review),
                      Card(
                          color: theme.colorScheme.primaryContainer,
                          child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                        'Kept  ${gbp(review.totalIn - review.totalOut)}',
                                        style: theme.textTheme.headlineSmall),
                                    Text(
                                        'In ${gbp(review.totalIn)}  ·  Out ${gbp(review.totalOut)}'),
                                    Text(
                                        'Eating out ${gbp(review.foodTotal)}  ·  Waste ${gbp(review.waste)}'),
                                  ]))),
                      Text(
                          '${review.periods} of 12 months have entries. This month is in progress. Credits include refunds.'),
                      heading('Monthly cash flow'),
                      const Text(
                          'Income above, spending by category below. Tap a month for its payments.'),
                      for (final m in months)
                        InkWell(
                            onTap: () => details(
                                DateFormat('MMMM yyyy').format(m.start),
                                review.entries.where((e) =>
                                    e.spent > 0 &&
                                    e.when.month == m.start.month)),
                            child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 7),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                          '${DateFormat('MMM').format(m.start)}   +${gbp(m.income)}    −${gbp(m.out)}    Kept ${gbp(m.kept)}'),
                                      const SizedBox(height: 4),
                                      FractionallySizedBox(
                                          widthFactor: m.income / biggest,
                                          child:
                                              Container(height: 6, color: ink)),
                                      const SizedBox(height: 3),
                                      Row(children: [
                                        for (final name in categories)
                                          if (m.byCategory.containsKey(name))
                                            Expanded(
                                                flex: m.byCategory[name]!,
                                                child: GestureDetector(
                                                    onTap: () => details(
                                                        name,
                                                        review.entries.where(
                                                            (e) =>
                                                                e.spent > 0 &&
                                                                e.when.month ==
                                                                    m.start
                                                                        .month &&
                                                                e.category ==
                                                                    name)),
                                                    child: Container(
                                                        height: 12,
                                                        color: colors[name]))),
                                        if (m.out < biggest)
                                          Spacer(flex: biggest - m.out),
                                      ])
                                    ]))),
                      ExpansionTile(title: const Text('Categories'), children: [
                        for (final name in categories)
                          ListTile(
                              leading: CircleAvatar(
                                  radius: 7, backgroundColor: colors[name]),
                              title: Text(name),
                              trailing: Text(gbp(review.categories[name]!)),
                              onTap: () => details(
                                  name,
                                  review.entries.where((e) =>
                                      e.spent > 0 && e.category == name)))
                      ]),
                      heading('Eating out'),
                      Text(
                          'At this rate, eating out costs you ${gbp(food)} a year. Meal prepping would cost about £1,200.',
                          style: theme.textTheme.titleMedium),
                      Text(
                          '${gbp(review.foodTotal)} recorded · ${gbp((food / 52).round())}/week · ${gbp((food / 12).round())}/month'),
                      const Text(
                          'Estimate based on months with entries. Meal prep assumes £100 a month.'),
                      ExpansionTile(
                          title: const Text('Most visited'),
                          children:
                              review.foodMerchants.map(merchantRow).toList()),
                      ExpansionTile(
                          title: const Text('Day and time · local'),
                          children: [
                            for (final (i, n) in review.weekdays.indexed)
                              ListTile(
                                  dense: true,
                                  title: Text(days[i]),
                                  trailing: Text(gbp(n))),
                            const Divider(),
                            for (final (i, n) in review.hours.indexed)
                              if (n > 0)
                                ListTile(
                                    dense: true,
                                    title: Text(
                                        '${i.toString().padLeft(2, '0')}:00'),
                                    trailing: Text(gbp(n)),
                                    onTap: () => details(
                                        'Eating out',
                                        review.food
                                            .where((e) => e.when.hour == i)))
                          ]),
                      ExpansionTile(
                          title: const Text('Top 20 merchants'),
                          children: review.merchants
                              .take(20)
                              .map(merchantRow)
                              .toList()),
                      heading('Possible subscriptions'),
                      if (subscriptions.isEmpty)
                        const Text(
                            'No similar charges for three months in a row.'),
                      for (final m in subscriptions)
                        SwitchListTile(
                            title: Text(
                                '${m.name} · ${gbp(m.subscription.first.spent * 12)}/year'),
                            subtitle: Text(
                                'Still need this? ${renew.containsKey(m.key) ? renew[m.key] ? 'Yes' : 'No' : 'Assume yes'} · local note only'),
                            value: renew[m.key] ?? true,
                            onChanged: (v) async {
                              setState(() => renew[m.key] = v);
                              await store.setJson(renewKey, renew);
                            }),
                      heading('Waste per month'),
                      SizedBox(
                          height: 70,
                          child: CustomPaint(painter: _WasteLine(months, ink))),
                      Wrap(spacing: 10, children: [
                        for (final m in months)
                          Text(
                              '${DateFormat('MMM').format(m.start)} ${gbp(m.waste)}')
                      ]),
                      if (!widget.sortFirst) ...sorting(review),
                    ]
                  ])));
  }
}

class _WasteLine extends CustomPainter {
  _WasteLine(this.months, this.color);
  final List<Month> months;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final peak = months.fold<int>(1, (v, m) => math.max(v, m.waste));
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2;
    Offset? prev;
    for (final (i, m) in months.indexed) {
      final p = Offset(4 + (size.width - 8) * i / 11,
          size.height - 4 - (size.height - 8) * m.waste / peak);
      if (prev != null) canvas.drawLine(prev, p, paint);
      canvas.drawCircle(p, 3, paint);
      prev = p;
    }
  }

  @override
  bool shouldRepaint(_WasteLine old) =>
      old.months != months || old.color != color;
}
