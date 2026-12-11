// Kerb: category caps list and editor. Dependencies are injected so it is
// widget-tested in a plain MaterialApp; CapsPage wraps it in PageFramework.

import 'dart:async';

import 'package:budget/kerb/caps/caps_math.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:flutter/material.dart';

class CapsBody extends StatefulWidget {
  const CapsBody({
    super.key,
    this.store,
    required this.txns,
    required this.categories,
    this.clock,
    this.onFirstCapSaved,
  });

  final KerbStore? store;
  final KerbTxnSource txns;
  final KerbCategorySource categories;
  final DateTime Function()? clock;

  /// Called after the first cap is saved (asks for notification permission).
  final Future<void> Function()? onFirstCapSaved;

  @override
  State<CapsBody> createState() => _CapsBodyState();
}

class _CapsBodyState extends State<CapsBody> {
  bool _loaded = false;
  List<CategoryCap> _caps = const [];
  PaydaySettings? _payday;
  List<CategoryInfo> _categories = const [];
  List<KerbTxn> _txns = const [];
  DateRange? _range;
  StreamSubscription<List<KerbTxn>>? _txnSub;
  StreamSubscription<List<CategoryInfo>>? _catSub;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _catSub = widget.categories.watchExpenseCategories().listen((cats) {
      if (mounted) setState(() => _categories = cats);
    });
    _reload();
  }

  @override
  void dispose() {
    _txnSub?.cancel();
    _catSub?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    final List<CategoryCap> caps = await CapsStore(widget.store).loadCaps();
    final PaydaySettings? payday = await PaydayStore(widget.store).load();
    if (!mounted) return;
    setState(() {
      _caps = caps;
      _payday = payday;
      _loaded = true;
    });
    final DateRange range = coveringRange(caps, _now(), payday: payday);
    if (range != _range) {
      _range = range;
      await _txnSub?.cancel();
      _txnSub = widget.txns.watchRange(range).listen((list) {
        if (mounted) setState(() => _txns = list);
      });
    }
  }

  Future<void> _edit(CategoryInfo category, CategoryCap? existing) async {
    final _CapEditResult? result = await showDialog<_CapEditResult>(
      context: context,
      builder: (_) => _CapEditor(category: category, existing: existing),
    );
    if (result == null) return;
    final CapsStore store = CapsStore(widget.store);
    if (result.remove) {
      await store.removeCap(category.pk);
    } else if (result.cap != null) {
      final bool first = _caps.isEmpty;
      await store.setCap(result.cap!);
      if (first) await widget.onFirstCapSaved?.call();
    }
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox(height: 200);
    final ThemeData theme = Theme.of(context);
    final DateTime now = _now();
    final Map<String, CategoryCap> capsByPk = {
      for (final CategoryCap c in _caps) c.categoryPk: c
    };
    final Map<String, CapStatus> statusByPk = {
      for (final CapStatus s
          in computeCapStatuses(_caps, _txns, now, payday: _payday))
        s.cap.categoryPk: s
    };
    final List<CategoryInfo> sorted = List.of(_categories)
      ..sort((a, b) {
        final CapStatus? sa = statusByPk[a.pk];
        final CapStatus? sb = statusByPk[b.pk];
        if ((sa == null) != (sb == null)) return sa == null ? 1 : -1;
        if (sa != null && sb != null) {
          return sb.fraction.compareTo(sa.fraction);
        }
        return a.order.compareTo(b.order);
      });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
          child: Text(
            "Set a weekly or monthly limit for any category. Kerb warns you "
            "at 80% and again when you hit the cap.",
            style: theme.textTheme.bodyMedium,
          ),
        ),
        if (_categories.isEmpty)
          const Padding(
            padding: EdgeInsets.all(18),
            child: Text("No expense categories yet."),
          ),
        for (final CategoryInfo c in sorted)
          _CapTile(
            key: ValueKey("cap-${c.pk}"),
            category: c,
            cap: capsByPk[c.pk],
            status: statusByPk[c.pk],
            onTap: () => _edit(c, capsByPk[c.pk]),
          ),
      ],
    );
  }
}

Color capStateColour(ColorScheme scheme, CapState state) => switch (state) {
      CapState.ok => scheme.primary,
      CapState.warning => scheme.tertiary,
      CapState.over => scheme.error,
    };

class _CapTile extends StatelessWidget {
  const _CapTile({
    super.key,
    required this.category,
    required this.cap,
    required this.status,
    required this.onTap,
  });

  final CategoryInfo category;
  final CategoryCap? cap;
  final CapStatus? status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final int? colour = category.colourValue;
    final CapStatus? s = status;
    final Widget leading = CircleAvatar(
      radius: 16,
      backgroundColor:
          colour == null ? scheme.secondaryContainer : Color(colour),
      child: Text(
        category.name.isEmpty ? "?" : category.name.characters.first,
        style: text.labelLarge?.copyWith(
            color: colour == null ? scheme.onSecondaryContainer : Colors.white,
            fontWeight: FontWeight.bold),
      ),
    );
    if (cap == null || s == null) {
      return ListTile(
        leading: leading,
        title: Text(category.name),
        subtitle: const Text("No cap"),
        trailing: Icon(Icons.add_rounded, color: scheme.primary),
        onTap: onTap,
      );
    }
    final CapState state = s.state;
    final Color stateColour = capStateColour(scheme, state);
    final String stateText = switch (state) {
      CapState.ok => "${formatGbp(s.remaining)} left",
      CapState.warning => "${(s.fraction * 100).floor()}% used",
      CapState.over =>
        s.overBy > 0 ? "Over by ${formatGbp(s.overBy)}" : "Cap reached",
    };
    return ListTile(
      leading: leading,
      title: Row(
        children: [
          Expanded(child: Text(category.name)),
          Text(
            stateText,
            key: ValueKey("capState-${category.pk}"),
            style: text.labelLarge?.copyWith(
                color: stateColour,
                fontWeight:
                    state == CapState.ok ? FontWeight.normal : FontWeight.bold),
          ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: s.fraction.clamp(0.0, 1.0).toDouble(),
              minHeight: 6,
              color: stateColour,
              backgroundColor: scheme.onSurface.withOpacity(0.1),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            "${formatGbp(s.spent)} / ${formatGbp(s.cap.limit)} "
            "${capPeriodNoun(s.cap.period)} · resets "
            "${formatShortDate(s.range.end)}",
            style: text.bodySmall,
          ),
        ],
      ),
      onTap: onTap,
    );
  }
}

class _CapEditResult {
  const _CapEditResult.save(CategoryCap this.cap) : remove = false;
  const _CapEditResult.remove()
      : cap = null,
        remove = true;
  final CategoryCap? cap;
  final bool remove;
}

class _CapEditor extends StatefulWidget {
  const _CapEditor({required this.category, this.existing});
  final CategoryInfo category;
  final CategoryCap? existing;

  @override
  State<_CapEditor> createState() => _CapEditorState();
}

class _CapEditorState extends State<_CapEditor> {
  late final TextEditingController _amount = TextEditingController(
      text: widget.existing == null
          ? ""
          : widget.existing!.limit.toStringAsFixed(2));
  late CapPeriod _period = widget.existing?.period ?? CapPeriod.weekly;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    final double? value = parseMoneyMagnitude(_amount.text);
    if (value == null || value <= 0) {
      setState(() => _error = "Enter an amount, e.g. 50");
      return;
    }
    Navigator.of(context).pop(_CapEditResult.save(CategoryCap(
        categoryPk: widget.category.pk, limit: value, period: _period)));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text("Cap for ${widget.category.name}"),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const ValueKey("capAmount"),
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: "Limit",
              prefixText: "£",
              errorText: _error,
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final CapPeriod p in CapPeriod.values)
                ChoiceChip(
                  key: ValueKey("period-${p.name}"),
                  label: Text(capPeriodLabel(p)),
                  selected: _period == p,
                  onSelected: (_) => setState(() => _period = p),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            switch (_period) {
              CapPeriod.weekly => "Monday to Sunday",
              CapPeriod.monthly => "1st to the end of the month",
              CapPeriod.payPeriod =>
                "Payday to payday (calendar month until payday is set up)",
            },
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        if (widget.existing != null)
          TextButton(
            key: const ValueKey("removeCap"),
            onPressed: () =>
                Navigator.of(context).pop(const _CapEditResult.remove()),
            child: Text("Remove",
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text("Cancel"),
        ),
        FilledButton(
          key: const ValueKey("saveCap"),
          onPressed: _save,
          child: const Text("Save"),
        ),
      ],
    );
  }
}
