// Kerb: list and editor for fixed commitments. The store is injected so it
// is widget-tested on its own.

import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:flutter/material.dart';

class BillsBody extends StatefulWidget {
  const BillsBody({super.key, this.store});
  final KerbStore? store;

  @override
  State<BillsBody> createState() => _BillsBodyState();
}

class _BillsBodyState extends State<BillsBody> {
  List<Bill>? _bills;
  BillsStore get _store => BillsStore(widget.store);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<Bill> bills = await _store.load();
    if (mounted) setState(() => _bills = bills);
  }

  Future<void> _edit([Bill? bill]) async {
    final _Edited? result = await showDialog<_Edited>(
        context: context, builder: (_) => _BillEditor(bill));
    if (result == null) return;
    final Bill? saved = result.bill;
    saved == null ? await _store.remove(bill!.id) : await _store.put(saved);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final List<Bill>? bills = _bills;
    if (bills == null) return const SizedBox(height: 200);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(18, 8, 18, 12),
          child: Text(
              "List every fixed payment: rent, money you send family, phone, "
              "subscriptions. Kerb holds back the ones due before payday, so "
              "safe to spend never counts money that's already promised."),
        ),
        for (final Bill b in bills)
          ListTile(
            title: Text(b.name),
            subtitle: Text(b.canRecognise
                ? "${b.scheduleText} · payee \"${b.keyword}\""
                : b.scheduleText),
            trailing: Text(formatGbpCompact(b.pence / 100)),
            onTap: () => _edit(b),
          ),
        Padding(
          padding: const EdgeInsets.all(18),
          child: FilledButton.icon(
            key: const ValueKey("kerbAddBill"),
            onPressed: _edit,
            icon: const Icon(Icons.add),
            label: const Text("Add a bill"),
          ),
        ),
      ],
    );
  }
}

class _Edited {
  const _Edited(this.bill);

  /// Null to delete.
  final Bill? bill;
}

class _BillEditor extends StatefulWidget {
  const _BillEditor(this.existing);
  final Bill? existing;

  @override
  State<_BillEditor> createState() => _BillEditorState();
}

class _BillEditorState extends State<_BillEditor> {
  late final Bill? _old = widget.existing;
  late final TextEditingController _name =
      TextEditingController(text: _old?.name);
  late final TextEditingController _amount = TextEditingController(
      text: _old == null
          ? ""
          : formatGbpCompact(_old!.pence / 100).replaceAll("£", ""));
  late final TextEditingController _day =
      TextEditingController(text: "${_old?.day ?? 1}");
  late final TextEditingController _keyword =
      TextEditingController(text: _old?.keyword);
  late BillSchedule _schedule = _old?.schedule ?? BillSchedule.monthly;
  late DateTime? _anchor = _old?.anchor;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _amount, _day, _keyword]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final int pence = ((parseMoneyMagnitude(_amount.text) ?? 0) * 100).round();
    final int? day = int.tryParse(_day.text.trim());
    final bool monthly = _schedule == BillSchedule.monthly;
    final String? error = _name.text.trim().isEmpty
        ? "Give it a name."
        : pence <= 0
            ? "Enter an amount, e.g. 12.50."
            : monthly && (day == null || day < 1 || day > 31)
                ? "Enter a day from 1 to 31."
                : !monthly && _anchor == null
                    ? "Pick a date it's due."
                    : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(_Edited(Bill(
      id: _old?.id ?? "bill-${DateTime.now().microsecondsSinceEpoch}",
      name: _name.text.trim(),
      pence: pence,
      schedule: _schedule,
      day: monthly ? day! : 1,
      anchor: monthly ? null : _anchor,
      keyword: _keyword.text.trim(),
    )));
  }

  Future<void> _pickAnchor() async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _anchor ?? now,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 2),
    );
    if (picked != null) setState(() => _anchor = dateOnly(picked));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(_old == null ? "Add a bill" : "Edit bill"),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey("billName"),
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: "Name"),
              ),
              TextField(
                key: const ValueKey("billAmount"),
                controller: _amount,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: "Amount", prefixText: "£"),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<BillSchedule>(
                key: const ValueKey("billSchedule"),
                value: _schedule,
                decoration: const InputDecoration(labelText: "How often"),
                items: const [
                  DropdownMenuItem(
                      value: BillSchedule.monthly, child: Text("Monthly")),
                  DropdownMenuItem(
                      value: BillSchedule.weekly, child: Text("Every week")),
                  DropdownMenuItem(
                      value: BillSchedule.fourWeekly,
                      child: Text("Every 4 weeks")),
                ],
                onChanged: (s) => setState(() => _schedule = s ?? _schedule),
              ),
              if (_schedule == BillSchedule.monthly)
                TextField(
                  key: const ValueKey("billDay"),
                  controller: _day,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: "Day of the month",
                      helperText: "Weekends and bank holidays count as due the "
                          "working day before.",
                      helperMaxLines: 2),
                )
              else
                TextButton(
                  key: const ValueKey("billAnchor"),
                  onPressed: _pickAnchor,
                  child: Text(_anchor == null
                      ? "Pick a date it's due"
                      : "Due ${formatShortDateWithYear(_anchor!)}"),
                ),
              TextField(
                key: const ValueKey("billKeyword"),
                controller: _keyword,
                decoration: const InputDecoration(
                    labelText: "Payee in Monzo (optional)",
                    helperText: "Lets Kerb tick it off when it's paid. Without "
                        "it, Kerb assumes it was paid on the due date.",
                    helperMaxLines: 3),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
            ],
          ),
        ),
        actions: [
          if (_old != null)
            TextButton(
                onPressed: () => Navigator.of(context).pop(const _Edited(null)),
                child: const Text("Delete")),
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text("Cancel")),
          FilledButton(onPressed: _save, child: const Text("Save")),
        ],
      );
}
