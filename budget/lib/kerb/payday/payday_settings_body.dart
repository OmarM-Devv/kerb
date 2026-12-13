// Kerb: payday budget settings form. Saves to KerbStore on every change.
// Dependencies are injected so it is widget-tested in a plain MaterialApp;
// PaydaySettingsPage wraps it in Cashew's PageFramework.

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:flutter/material.dart';

class PaydaySettingsBody extends StatefulWidget {
  const PaydaySettingsBody({super.key, this.store, this.clock});

  final KerbStore? store;
  final DateTime Function()? clock;

  @override
  State<PaydaySettingsBody> createState() => _PaydaySettingsBodyState();
}

String _ordinal(int n) {
  if (n >= 11 && n <= 13) return "${n}th";
  return switch (n % 10) {
    1 => "${n}st",
    2 => "${n}nd",
    3 => "${n}rd",
    _ => "${n}th",
  };
}

String _moneyText(double v) => v <= 0 ? "" : v.toStringAsFixed(2);

class _PaydaySettingsBodyState extends State<PaydaySettingsBody> {
  PaydaySettings _s = const PaydaySettings();
  bool _loaded = false;
  final TextEditingController _income = TextEditingController();
  final TextEditingController _overtime = TextEditingController();
  final TextEditingController _setAside = TextEditingController();

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _income.dispose();
    _overtime.dispose();
    _setAside.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final PaydaySettings s =
        await PaydayStore(widget.store).load() ?? const PaydaySettings();
    if (!mounted) return;
    setState(() {
      _s = s;
      _income.text = _moneyText(s.expectedIncome);
      _overtime.text = _moneyText(s.expectedOvertime);
      _setAside.text = _moneyText(s.setAside);
      _loaded = true;
    });
  }

  Future<void> _update(PaydaySettings next) async {
    setState(() => _s = next);
    await PaydayStore(widget.store).save(next);
  }

  Future<void> _pickAnchor() async {
    final DateTime now = _now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _s.anchorDate ?? dateOnly(now),
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 2, 12, 31),
      helpText: "A recent payday",
    );
    if (picked != null) await _update(_s.copyWith(anchorDate: dateOnly(picked)));
  }

  Widget _section(String title) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 4),
      child: Text(title,
          style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
    );
  }

  Widget _moneyField({
    required Key key,
    required TextEditingController controller,
    required String label,
    String? helper,
    required ValueChanged<double> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
      child: TextField(
        key: key,
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 3,
          prefixText: "£",
          border: const OutlineInputBorder(),
        ),
        onChanged: (v) => onChanged(parseMoneyMagnitude(v) ?? 0),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox(height: 200);
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section("When do you get paid?"),
        RadioListTile<PaydayRule>(
          key: const ValueKey("rule-fixedDay"),
          value: PaydayRule.fixedDay,
          groupValue: _s.rule,
          title: const Text("Same date each month"),
          onChanged: (r) => _update(_s.copyWith(rule: r)),
        ),
        RadioListTile<PaydayRule>(
          key: const ValueKey("rule-lastWorkingDay"),
          value: PaydayRule.lastWorkingDay,
          groupValue: _s.rule,
          title: const Text("Last working day of the month"),
          onChanged: (r) => _update(_s.copyWith(rule: r)),
        ),
        RadioListTile<PaydayRule>(
          key: const ValueKey("rule-fourWeekly"),
          value: PaydayRule.fourWeekly,
          groupValue: _s.rule,
          title: const Text("Every 4 weeks"),
          onChanged: (r) => _update(_s.copyWith(rule: r)),
        ),
        if (_s.rule == PaydayRule.fixedDay)
          ListTile(
            title: const Text("Day of the month"),
            subtitle: const Text("Short months use their last day"),
            trailing: DropdownButton<int>(
              key: const ValueKey("dayOfMonth"),
              value: _s.dayOfMonth,
              items: [
                for (int d = 1; d <= 31; d++)
                  DropdownMenuItem(value: d, child: Text(_ordinal(d))),
              ],
              onChanged: (d) {
                if (d != null) _update(_s.copyWith(dayOfMonth: d));
              },
            ),
          ),
        if (_s.rule == PaydayRule.fourWeekly)
          ListTile(
            key: const ValueKey("anchorDate"),
            title: const Text("A recent payday"),
            subtitle: Text(_s.anchorDate == null
                ? "Tap to choose one, then Kerb counts every 28 days"
                : formatShortDateWithYear(_s.anchorDate!)),
            trailing: const Icon(Icons.calendar_month_rounded),
            onTap: _pickAnchor,
          ),
        if (_s.rule != PaydayRule.lastWorkingDay)
          SwitchListTile(
            key: const ValueKey("weekendToPreviousFriday"),
            title: const Text("If payday is a weekend, paid the Friday before"),
            value: _s.weekendToPreviousFriday,
            onChanged: (v) =>
                _update(_s.copyWith(weekendToPreviousFriday: v)),
          ),
        SwitchListTile(
          key: const ValueKey("skipBankHolidays"),
          title: const Text("Skip bank holidays (England & Wales)"),
          subtitle: const Text(
              "If payday is a bank holiday, paid the working day before"),
          value: _s.skipBankHolidays,
          onChanged: (v) => _update(_s.copyWith(skipBankHolidays: v)),
        ),
        _section("Income each pay period"),
        _moneyField(
          key: const ValueKey("expectedIncome"),
          controller: _income,
          label: "Expected take-home pay",
          helper: "Your usual pay after tax, without overtime",
          onChanged: (v) => _update(_s.copyWith(expectedIncome: v)),
        ),
        _moneyField(
          key: const ValueKey("expectedOvertime"),
          controller: _overtime,
          label: "Expected overtime (optional)",
          onChanged: (v) => _update(_s.copyWith(expectedOvertime: v)),
        ),
        SwitchListTile(
          key: const ValueKey("countOvertime"),
          title: const Text("Count expected overtime in safe-to-spend"),
          subtitle: const Text(
              "Off by default: overtime isn't guaranteed until it's paid"),
          value: _s.countOvertime,
          onChanged: (v) => _update(_s.copyWith(countOvertime: v)),
        ),
        SwitchListTile(
          key: const ValueKey("useActualIncomeIfHigher"),
          title: const Text("Use actual income if it's more"),
          subtitle: const Text(
              "When the income logged this period beats what you expected"),
          value: _s.useActualIncomeIfHigher,
          onChanged: (v) => _update(_s.copyWith(useActualIncomeIfHigher: v)),
        ),
        _moneyField(
          key: const ValueKey("setAside"),
          controller: _setAside,
          label: "Money to keep aside (optional)",
          helper: "Extra reserve each period. Leave out bills, caps and savings already included in your payday plan.",
          onChanged: (v) => _update(_s.copyWith(setAside: v)),
        ),
        _section("Preview"),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
          child: _Preview(settings: _s, now: _now()),
        ),
        if (!_s.isConfigured)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Text(
              _s.isValid
                  ? "Add your expected take-home pay to see safe-to-spend "
                      "on the home screen."
                  : "Choose a recent payday to start the 4-weekly count.",
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.settings, required this.now});
  final PaydaySettings settings;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    if (!settings.isValid) {
      return Text("Choose a recent payday to see your pay periods.",
          style: text.bodyMedium);
    }
    final DateRange period = currentPayPeriod(settings, now);
    final List<DateTime> next = upcomingPaydays(settings, now, 3);
    final int daysLeft = daysLeftIncludingToday(period, now);
    final double budget =
        settings.expectedIncomeForPeriod - settings.setAside;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      key: const ValueKey("paydayPreview"),
      children: [
        Text(
            "This pay period: ${formatShortDate(period.start)} to "
            "${formatShortDate(period.lastDay)}",
            style: text.bodyMedium),
        Text(
            "Next payday: ${formatShortDate(period.end)} "
            "($daysLeft ${daysLeft == 1 ? "day" : "days"} left, counting today)",
            style: text.bodyMedium),
        Text("Then: ${next.skip(1).map(formatShortDate).join(", ")}",
            style: text.bodyMedium),
        const SizedBox(height: 6),
        const Text("Before planned savings and outstanding bills"),
        Text("Spendable each period: ${formatGbp(budget < 0 ? 0 : budget)}",
            style: text.bodyMedium?.copyWith(fontWeight: FontWeight.bold)),
      ],
    );
  }
}
