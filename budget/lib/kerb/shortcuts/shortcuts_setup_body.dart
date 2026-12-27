// Kerb: in-app guide for the Apple Pay auto-log Shortcuts automation, with
// a "Test it" button and a copyable URL template. Dependencies are injected
// so it is widget-tested; ShortcutsSetupPage wraps it in PageFramework.

import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/shortcuts/apple_pay_logger.dart';
import 'package:budget/kerb/shortcuts/shortcuts_steps.dart';
import 'package:budget/kerb/shortcuts/tap_log.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class ShortcutsSetupBody extends StatefulWidget {
  const ShortcutsSetupBody({
    super.key,
    required this.runTest,
    this.iosMajor,
    this.openShortcuts,
    this.lastTap,
  });

  /// Logs a £0.01 payment through the real Apple Pay path, then deletes it.
  final Future<ApplePayLogResult> Function() runTest;

  /// Decides which steps to show first. Null if unknown.
  final int? iosMajor;
  final Future<bool> Function(Uri url)? openShortcuts;
  final Future<LoggedTap?> Function()? lastTap;

  @override
  State<ShortcutsSetupBody> createState() => _ShortcutsSetupBodyState();
}

String lastTapText(LoggedTap? t) {
  if (t == null) {
    return "No Apple Pay payments logged yet. Pay for something small to "
        "check your automation.";
  }
  final DateTime at = t.time.toLocal();
  final String place = t.merchant.isEmpty ? "" : " at ${t.merchant}";
  return "Last payment logged: ${formatGbp(t.pence.abs() / 100)}$place, "
      "${formatShortDate(at)} ${at.hour.toString().padLeft(2, "0")}:"
      "${at.minute.toString().padLeft(2, "0")}.";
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
  late bool _inside = automationsInsideShortcuts(widget.iosMajor);
  String? _status;

  @override
  void initState() {
    super.initState();
    TapLog.added.addListener(_loadStatus);
    _loadStatus();
  }

  @override
  void dispose() {
    TapLog.added.removeListener(_loadStatus);
    super.dispose();
  }

  Future<void> _loadStatus() async {
    final LoggedTap? t = await widget.lastTap?.call();
    if (mounted) setState(() => _status = lastTapText(t));
  }

  Future<void> _openShortcuts() async {
    bool opened = false;
    try {
      opened = await widget.openShortcuts
              ?.call(shortcutsUrl(insideShortcuts: _inside)) ??
          false;
    } catch (_) {
      // Shortcuts can be deleted like any app.
    }
    if (opened || !mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        content: Text("Couldn't open Shortcuts. Is it installed?")));
  }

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

  Widget _steps(List<String> steps) {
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
                  child: Text("${i + 1}.",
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
        if (_status != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
            child: Text(_status!,
                key: const ValueKey("lastTap"),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
          ),
        _heading(_inside
            ? "Set it up once (iOS 27 or later)"
            : "Set it up once (iOS 17 to 26)"),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
          child: FilledButton.icon(
            key: const ValueKey("openShortcuts"),
            onPressed: _openShortcuts,
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text("Open Shortcuts"),
          ),
        ),
        _steps(_inside ? newSteps : oldSteps),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: TextButton(
              key: const ValueKey("otherVersion"),
              onPressed: () => setState(() => _inside = !_inside),
              child: Text(_inside
                  ? "Steps for iOS 17 to 26"
                  : "Steps for iOS 27 or later"),
            ),
          ),
        ),
        ExpansionTile(
          key: const ValueKey("linkInstead"),
          title: const Text("Can't find Kerb's action?"),
          subtitle: const Text("Use a link. It opens Kerb each time you pay."),
          shape: const Border(),
          tilePadding: const EdgeInsets.symmetric(horizontal: 18),
          children: [
            _steps(urlSteps),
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
                        icon: Icon(
                            _copied ? Icons.check_rounded : Icons.copy_rounded),
                        label: Text(_copied ? "Copied" : "Copy"),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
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
                Expanded(child: Text(note, style: theme.textTheme.bodyMedium)),
              ],
            ),
          ),
        _heading("Test it"),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Text(
            "Logs a £0.01 payment in Kerb, then deletes it. Only a real "
            "payment checks the automation in Shortcuts.",
            style: theme.textTheme.bodyMedium,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
          child: FilledButton.tonalIcon(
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
