// Kerb: list and editor for fixed commitments. The store is injected so it
// is widget-tested on its own.

import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/savings/savings_math.dart';
import 'package:flutter/material.dart';

class BillsBody extends StatefulWidget {
  const BillsBody(
      {super.key,
      this.store,
      this.plan,
      this.expected = const [],
      this.onStopped,
      this.onNotStopped});
  final KerbStore? store;

  /// What's due this pay period, to list what's still held back.
  final BillPlan? plan;

  /// Payments Kerb expects from past ones and hasn't seen, and what to do
  /// when he says one has stopped, or takes that back.
  final List<SpottedBill> expected;
  final Future<void> Function(SpottedBill)? onStopped, onNotStopped;

  @override
  State<BillsBody> createState() => _BillsBodyState();
}

class _BillsBodyState extends State<BillsBody> {
  List<Bill>? _bills;
  final Set<String> _stopped = {};

  /// What he just ticked off or stopped, to undo a slip: held back money
  /// becomes spendable straight away.
  final Map<String, ({String text, Future<void> Function() undo})> _done = {};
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
    if (saved == null) {
      await _store.remove(bill!.id);
    } else {
      // A change counts from this pay period on; earlier ones keep the old
      // amount, date and payee.
      final DateTime from = widget.plan?.period.start ?? DateTime.now();
      await _store.put(bill == null ? saved : bill.revised(saved, from));
    }
    await _load();
  }

  Future<void> _markPaid(List<BillDue> dues, {KerbTxn? by}) async {
    final Bill bill = dues.first.bill;
    // A payment to someone Kerb didn't know: look for them from now on.
    final String? payee =
        by == null || normaliseMerchant(by.name).isEmpty ? null : by.name;
    final List<DateTime> dates = [for (final BillDue d in dues) d.due];
    await _store.markPaid(bill.id, dates, payee: payee);
    if (by == null) {
      _done[bill.id] = (
        text: "${bill.name} marked as paid",
        undo: () async {
          await _store.unmarkPaid(bill.id, dates);
          await _load();
        }
      );
    }
    await _load();
  }

  Future<void> _stop(SpottedBill s) async {
    setState(() {
      _stopped.add(s.key);
      _done["spotted ${s.key}"] = (
        text: "${s.name} not held back any more",
        undo: () async {
          setState(() => _stopped.remove(s.key));
          await widget.onNotStopped?.call(s);
        }
      );
    });
    await widget.onStopped?.call(s);
  }

  Widget _undo(String key) => ListTile(
        title: Text(_done[key]!.text),
        trailing: TextButton(
          key: ValueKey("undo-$key"),
          onPressed: () {
            final undo = _done[key]!.undo;
            setState(() => _done.remove(key));
            undo();
          },
          child: const Text("Undo"),
        ),
      );

  static String _amount(int pence) => formatGbpCompact(pence / 100);

  /// One bill's due dates still held back. Late ones share a row, so one tap
  /// clears them.
  Widget _due(List<BillDue> dues, BillPlan plan) {
    final BillDue d = dues.first;
    final bool late = d.lateOn(plan.today);
    final int pence = dues.fold(0, (n, x) => n + x.pence);
    return ListTile(
      title: Text("${d.bill.name} · ${_amount(pence)}"),
      subtitle: Text(dues.length > 1
          ? "${dues.length} not seen leaving yet, due "
              "${dues.map((x) => formatShortDate(x.due)).join(", ")}"
          : late
              ? "Due ${formatShortDate(d.due)}, not seen leaving yet"
              : "Due ${formatShortDate(d.due)}"),
      trailing: TextButton(
        key: ValueKey("markPaid-${d.bill.id}-${isoDate(d.due)}"),
        onPressed: () => _markPaid(dues),
        child: const Text("Mark paid"),
      ),
    );
  }

  Widget _ask(BillDue d) {
    final KerbTxn t = d.maybe!;
    final bool known = d.bill.canRecognise &&
        normaliseMerchant(t.name).contains(normaliseMerchant(d.bill.keyword));
    return ListTile(
      title: Text("Was this your ${d.bill.name}?"),
      subtitle: Text("${_amount(-t.pence)}"
          "${t.name.trim().isEmpty ? "" : " to ${t.name.trim()}"} on "
          "${formatShortDate(t.date)}. Due ${formatShortDate(d.due)}, "
          "${_amount(d.pence)}."),
      trailing: FilledButton(
        key: ValueKey("yes-${d.bill.id}-${isoDate(d.due)}"),
        onPressed: () => _markPaid([d], by: known ? null : t),
        child: const Text("Yes"),
      ),
    );
  }

  Widget _spotted(SpottedBill s) => ListTile(
        title: Text("${s.name} · ${_amount(s.unpaid)}"),
        subtitle: Text(s.late == null
            ? "Expected about ${formatShortDate(s.expected)}, like last time"
            : "Usually leaves about ${formatShortDate(s.late!)}. "
                "Not seen yet."),
        trailing: TextButton(
          key: ValueKey("stopped-${s.key}"),
          onPressed: () => _stop(s),
          child: const Text("Stopped"),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final List<Bill>? bills = _bills;
    if (bills == null) return const SizedBox(height: 200);
    // The plan catches up a moment after a change here.
    final Map<String, Set<String>> marked = {
      for (final Bill b in bills) b.id: b.dismissed
    };
    final BillPlan? plan = widget.plan;
    final List<BillDue> held = [
      for (final BillDue d in plan?.unpaid ?? const <BillDue>[])
        if (marked[d.bill.id]?.contains(isoDate(d.due)) == false) d
    ];
    // Late ones of the same bill together, the rest one by one.
    final Map<String, List<BillDue>> rows = {};
    for (final BillDue d in held) {
      final String key = d.lateOn(plan!.today)
          ? d.bill.id
          : "${d.bill.id} ${isoDate(d.due)}";
      (rows[key] ??= []).add(d);
    }
    final List<SpottedBill> expected = [
      for (final SpottedBill s in widget.expected)
        if (!_stopped.contains(s.key)) s
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(18, 8, 18, 12),
          child: Text(
              "List every fixed payment: rent, money you send family, phone, "
              "subscriptions. Kerb holds back the ones due before payday, so "
              "safe to spend never counts money that's already promised. "
              "Moving home? Give the old rent a last date and the new one a "
              "first date, and add the deposit as a one-off."),
        ),
        for (final BillDue d in plan?.toCheck ?? const <BillDue>[])
          if (held.contains(d)) _ask(d),
        for (final SpottedBill s in expected)
          if (s.late != null) _spotted(s),
        for (final String key in _done.keys) _undo(key),
        if (rows.isNotEmpty || expected.any((s) => s.late == null)) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 8, 18, 0),
            child: Text("Held back until it leaves your account, or you say "
                "it's paid:"),
          ),
          for (final List<BillDue> d in rows.values) _due(d, plan!),
          for (final SpottedBill s in expected)
            if (s.late == null) _spotted(s),
          const Divider(),
        ],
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
  late DateTime? _start = _old?.start;
  late DateTime? _end = _old?.end;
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
    final bool once = _schedule == BillSchedule.once;
    final String? error = _name.text.trim().isEmpty
        ? "Give it a name."
        : pence <= 0
            ? "Enter an amount, e.g. 12.50."
            : monthly && (day == null || day < 1 || day > 31)
                ? "Enter a day from 1 to 31."
                : !monthly && _anchor == null
                    ? "Pick a date it's due."
                    : !once &&
                            _start != null &&
                            _end != null &&
                            _end!.isBefore(_start!)
                        ? "The last date is before the first."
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
      start: once ? null : _start,
      end: once ? null : _end,
      added: _old == null ? dateOnly(DateTime.now()) : _old!.added,
      dismissed: _old?.dismissed ?? const {},
    )));
  }

  Future<void> _pick(DateTime? current, ValueChanged<DateTime> set) async {
    final DateTime now = DateTime.now();
    DateTime first = DateTime(now.year - 2);
    DateTime last = DateTime(now.year + 5);
    if (current != null && current.isBefore(first)) first = current;
    if (current != null && current.isAfter(last)) last = current;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: first,
      lastDate: last,
    );
    if (picked != null) setState(() => set(dateOnly(picked)));
  }

  /// An optional first or last date, with a button to clear it.
  Widget _limit(String key, String label, String unset, DateTime? value,
          ValueChanged<DateTime?> set) =>
      Row(children: [
        Expanded(
          child: TextButton(
            key: ValueKey(key),
            onPressed: () => _pick(value, set),
            child: Text(value == null
                ? unset
                : "$label ${formatShortDateWithYear(value)}"),
          ),
        ),
        if (value != null)
          IconButton(
            tooltip: "Clear",
            onPressed: () => setState(() => set(null)),
            icon: const Icon(Icons.close),
          ),
      ]);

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
                  DropdownMenuItem(
                      value: BillSchedule.once, child: Text("Once")),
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
                      helperText: "On a weekend or bank holiday Kerb expects "
                          "it the next working day.",
                      helperMaxLines: 2),
                )
              else
                TextButton(
                  key: const ValueKey("billAnchor"),
                  onPressed: () => _pick(_anchor, (d) => _anchor = d),
                  child: Text(_anchor == null
                      ? "Pick a date it's due"
                      : "Due ${formatShortDateWithYear(_anchor!)}"),
                ),
              if (_schedule != BillSchedule.once) ...[
                _limit("billStart", "Starts", "First date (optional)", _start,
                    (d) => _start = d),
                _limit("billEnd", "Ends", "Last date (optional)", _end,
                    (d) => _end = d),
              ],
              TextField(
                key: const ValueKey("billKeyword"),
                controller: _keyword,
                decoration: const InputDecoration(
                    labelText: "Payee in Monzo (optional)",
                    helperText: "Lets Kerb tick it off when it's paid. Without "
                        "it, Kerb looks for the bill's name, or asks you.",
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
