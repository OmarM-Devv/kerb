// Kerb: emergency fund card and settings page.

import 'package:budget/kerb/emergency/emergency.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:flutter/material.dart';

String _money(int pence) => formatGbpCompact(pence / 100);

/// The Kerb-tab card, wired to live data.
class KerbFundCard extends StatelessWidget {
  const KerbFundCard({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: savings,
      builder: (context, _) => savings.loaded
          ? FundCard(
              fund: savings.fund,
              loadingPots: savings.loadingPots,
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const EmergencyFundPage())))
          : const SizedBox.shrink());
}

class FundCard extends StatelessWidget {
  const FundCard(
      {super.key, required this.fund, this.loadingPots = false, this.onTap});

  /// Null until he sets a target.
  final FundProgress? fund;
  final bool loadingPots;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final FundProgress? f = fund;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(
                    child: Text("Emergency fund", style: text.titleMedium)),
                const Icon(Icons.chevron_right),
              ]),
              if (f == null)
                const Text("Set a cash target for when things go wrong.")
              else ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                    value: f.fraction,
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(6)),
                const SizedBox(height: 6),
                Text("${_money(f.saved)} of ${_money(f.settings.target)}"),
                if (!f.full) Text("${_money(f.left)} left to save"),
                Text(f.outlook(_money), style: text.bodySmall),
                if (!f.potsKnown)
                  Text(
                      loadingPots
                          ? "Updating pots…"
                          : "Monzo pots not included right now",
                      style: text.bodySmall),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class EmergencyFundPage extends StatelessWidget {
  const EmergencyFundPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text("Emergency fund")),
      body: SafeArea(
          child: ListenableBuilder(
              listenable: savings,
              builder: (context, _) => FundEditor(
                  pots: savings.potList,
                  onSaved: () => Navigator.of(context).pop()))));
}

class FundEditor extends StatefulWidget {
  const FundEditor({super.key, this.store, required this.pots, this.onSaved});
  final KerbStore? store;

  /// Active pots; null when they can't be read right now.
  final List<MonzoPot>? pots;
  final VoidCallback? onSaved;

  @override
  State<FundEditor> createState() => _FundEditorState();
}

class _FundEditorState extends State<FundEditor> {
  final TextEditingController _target = TextEditingController();
  final TextEditingController _other = TextEditingController();
  Set<String>? _potIds;
  bool _loaded = false, _exists = false;
  String? _error;

  KerbStore get _store => widget.store ?? KerbStore.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _target.dispose();
    _other.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final FundSettings? f = await FundSettings.load(_store);
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _exists = f != null;
      if (f == null) return;
      _target.text = (f.target / 100).toStringAsFixed(2);
      if (f.other > 0) _other.text = (f.other / 100).toStringAsFixed(2);
      _potIds = f.potIds;
    });
  }

  Future<void> _save() async {
    final int target = targetPence(_target.text) ?? 0;
    final int? other =
        _other.text.trim().isEmpty ? 0 : targetPence(_other.text);
    if (target == 0 || other == null) {
      setState(() => _error = target == 0
          ? "Enter a target, e.g. 1000."
          : "Enter other savings as an amount, or leave it empty.");
      return;
    }
    await FundSettings.save(
        _store, FundSettings(target: target, other: other, potIds: _potIds));
    if (mounted) widget.onSaved?.call();
  }

  Future<void> _remove() async {
    await FundSettings.save(_store, null);
    if (mounted) widget.onSaved?.call();
  }

  void _toggle(String id, bool on) => setState(() {
        final Set<String> ids =
            _potIds ?? {for (final MonzoPot p in widget.pots!) p.id};
        _potIds = on ? {...ids, id} : ({...ids}..remove(id));
      });

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    final ThemeData theme = Theme.of(context);
    final List<MonzoPot>? pots = widget.pots;
    const TextInputType number = TextInputType.numberWithOptions(decimal: true);
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text("Cash you can reach quickly. Kerb fills this before your "
          "other savings goal, and money counted here isn't counted there."),
      const SizedBox(height: 16),
      TextField(
          key: const ValueKey("fundTarget"),
          controller: _target,
          keyboardType: number,
          decoration: const InputDecoration(
              labelText: "Target",
              prefixText: "£",
              border: OutlineInputBorder())),
      const SizedBox(height: 16),
      TextField(
          key: const ValueKey("fundOther"),
          controller: _other,
          keyboardType: number,
          decoration: const InputDecoration(
              labelText: "Other cash savings (optional)",
              helperText: "Money in other banks. Update it when it changes.",
              prefixText: "£",
              border: OutlineInputBorder())),
      const SizedBox(height: 16),
      Text("Monzo pots that count", style: theme.textTheme.titleMedium),
      if (pots == null)
        const Text("Connect Monzo to choose pots. Until you choose, every "
            "pot counts.")
      else if (pots.isEmpty)
        const Text("You have no pots in Monzo.")
      else ...[
        for (final MonzoPot p in pots)
          CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(p.name),
              subtitle: Text(_money(p.balancePence)),
              value: _potIds?.contains(p.id) ?? true,
              onChanged: (v) => _toggle(p.id, v ?? false)),
        Text(
            _potIds == null
                ? "New pots will count too."
                : "New pots won't count until you tick them.",
            style: theme.textTheme.bodySmall),
      ],
      if (_error != null)
        Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_error!,
                style: TextStyle(color: theme.colorScheme.error))),
      const SizedBox(height: 16),
      FilledButton(onPressed: _save, child: const Text("Save")),
      if (_exists)
        TextButton(
            onPressed: _remove, child: const Text("Remove emergency fund")),
    ]);
  }
}
