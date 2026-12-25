// Kerb: in-app guide for the Apple Pay auto-log Shortcuts automation, with
// a "Test it" button and a copyable URL template. Dependencies are injected
// so it is widget-tested; ShortcutsSetupPage wraps it in PageFramework.

import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/shortcuts/apple_pay_logger.dart';
import 'package:budget/kerb/shortcuts/shortcuts_steps.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class ShortcutsSetupBody extends StatefulWidget {
  const ShortcutsSetupBody({super.key, required this.runTest});

  /// Logs a £0.01 payment through the real Apple Pay path, then deletes it.
  final Future<ApplePayLogResult> Function() runTest;

  @override
  State<ShortcutsSetupBody> createState() => _ShortcutsSetupBodyState();
}

String describeTestResult(ApplePayLogResult r) {
  switch (r.status) {
    case ApplePayLogStatus.logged:
      final String safe = r.safeToSpend == null
          ? "Payday budget not set up yet, so no safe-to-spend figure."
          : "Safe to spend today would be "
              "${formatGbp(r.safeToSpend!.safeToSpendToday)}.";
      return "It works: a £0.01 test payment was logged and removed again. "
          "$safe";
    case ApplePayLogStatus.duplicateDelivery:
    case ApplePayLogStatus.alreadyFromMonzo:
      return "The test payment was treated as a duplicate. Wait two minutes "
          "and try again.";
    case ApplePayLogStatus.deferred:
      return "Close and reopen Kerb to finish restoring your backup first.";
    case ApplePayLogStatus.noCategory:
      return "Add an expense category first, then try again.";
    case ApplePayLogStatus.invalid:
    case ApplePayLogStatus.foreignCurrency:
    case ApplePayLogStatus.failed:
      return "The test payment couldn't be saved.";
  }
}

class _ShortcutsSetupBodyState extends State<ShortcutsSetupBody> {
  bool _testing = false;
  String? _testResult;
  bool _copied = false;

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    String message;
    try {
      message = describeTestResult(await widget.runTest());
    } catch (e) {
      message = "The test failed (${e.runtimeType}).";
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = message;
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(const ClipboardData(text: applePayUrlTemplate));
    if (mounted) setState(() => _copied = true);
  }

  Widget _heading(String text) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 6),
      child: Text(text,
          style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
    );
  }

  Widget _steps(List<String> steps, {int startAt = 1}) {
    final TextTheme text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (int i = 0; i < steps.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 28,
                  child: Text("${startAt + i}.",
                      style: text.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.bold)),
                ),
                Expanded(child: Text(steps[i], style: text.bodyMedium)),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final int next = automationSteps.length + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
          child: Text(
            "Log every Apple Pay tap the moment you pay, and see what's "
            "still safe to spend today.",
            style: theme.textTheme.bodyLarge,
          ),
        ),
        _heading("1. Create the automation"),
        _steps(automationSteps),
        _heading("2a. Recommended: Kerb's action (doesn't open the app)"),
        _steps(appIntentSteps, startAt: next),
        _heading("2b. Alternative: open a link (opens Kerb briefly)"),
        _steps(urlSteps, startAt: next),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
          child: Material(
            color: scheme.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      applePayUrlTemplate,
                      style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: "monospace",
                          color: scheme.onSecondaryContainer),
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey("copyUrlTemplate"),
                    onPressed: _copy,
                    icon: Icon(_copied
                        ? Icons.check_rounded
                        : Icons.copy_rounded),
                    label: Text(_copied ? "Copied" : "Copy"),
                  ),
                ],
              ),
            ),
          ),
        ),
        _heading("Good to know"),
        for (final String note in setupNotes)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(width: 4),
                Icon(Icons.info_outline_rounded,
                    size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(note, style: theme.textTheme.bodyMedium)),
              ],
            ),
          ),
        _heading("Test it"),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Text(
            "Logs a £0.01 payment through the same steps as a real one, then "
            "deletes it.",
            style: theme.textTheme.bodyMedium,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
          child: FilledButton.icon(
            key: const ValueKey("testApplePay"),
            onPressed: _testing ? null : _test,
            icon: const Icon(Icons.contactless_rounded),
            label: Text(_testing ? "Testing..." : "Test it"),
          ),
        ),
        if (_testResult != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
            child: Text(_testResult!,
                key: const ValueKey("testResult"),
                style: theme.textTheme.bodyMedium),
          ),
        const SizedBox(height: 24),
      ],
    );
  }
}
