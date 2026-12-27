// Kerb: keeps the needs and wants figures live for the home screen.
//
// Fed by FoodMonitor with the ledger it has already read, like SavingsMonitor,
// so edits, imports, syncs, settings changes and midnight all reach it.

import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/food/food.dart' show FoodRules;
import 'package:budget/kerb/glance/glance_math.dart';
import 'package:budget/kerb/glance/glance_model.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/review/data.dart' show choicesKey;
import 'package:budget/kerb/review/review.dart';
import 'package:flutter/foundation.dart';

final GlanceMonitor glance = GlanceMonitor();

/// Merchants he'd rather not be asked about, by key.
const String askSkippedKey = 'ask.skipped';

/// Null until the first [update].
class GlanceMonitor extends ValueNotifier<GlanceData?> {
  GlanceMonitor({
    KerbStore? store,
    KerbTxnSource txns = const DbKerbSources(),
    DateTime Function() clock = DateTime.now,
  })  : _store = store,
        _txns = txns,
        _clock = clock,
        super(null);

  final KerbStore? _store;
  final KerbTxnSource _txns;
  final DateTime Function() _clock;
  KerbStore get store => _store ?? KerbStore.instance;

  List<Entry>? _entries;
  FoodRules _rules = FoodRules({});
  Future<void> _tail = Future.value();

  /// The ledger from the last [update], newest first. Read-only.
  List<Entry> get entries => List.unmodifiable(_entries ?? const []);

  /// How [value] sorted [entries]. Null until the first [update].
  Sorter? sorter;

  /// [entries] must reach back to the start of the last pay period.
  Future<void> update(List<Entry> entries, FoodRules rules, DateTime now) =>
      _queue(() async {
        _entries = entries;
        _rules = rules;
        await _compute(now);
      });

  /// Saves the answer for a merchant where Review keeps it (null clears it).
  /// Applies to that merchant's past and future purchases.
  Future<void> choose(String merchantKey, Choice? choice) => _queue(() async {
        if (merchantKey.isEmpty) return;
        final Map<String, dynamic> choices =
            await store.getJson(choicesKey) ?? {};
        if (choice == null) {
          choices.remove(merchantKey);
        } else {
          choices[merchantKey] = choice.name;
        }
        await store.setJson(choicesKey, choices);
        // FoodMonitor listens to this, so the savings plan follows too.
        kerbBudgetSettingsChanged.value++;
        await _compute(_clock());
      });

  /// Never asks about this merchant again. It can still be sorted by hand.
  Future<void> skip(String merchantKey) => _queue(() async {
        if (merchantKey.isEmpty) return;
        await store.setJson(askSkippedKey,
            {...?await store.getJson(askSkippedKey), merchantKey: true});
        await _compute(_clock());
      });

  Future<void> _compute(DateTime now) async {
    final List<Entry>? entries = _entries;
    if (entries == null) return;
    final PaydaySettings? payday = await PaydayStore(store).load();
    final bool hasPayday = payday != null && payday.isValid;
    final periods = glancePeriods(
        payday,
        hasPayday
            ? await _txns.getRange(glanceFetchRange(payday, now))
            : const [],
        now);
    final Map<String, dynamic> choices = await store.getJson(choicesKey) ?? {};
    final Sorter sorted = Sorter(entries, choices, _rules,
        bills: await BillsStore(store).load());
    final Map<String, dynamic>? skipped = await store.getJson(askSkippedKey);
    sorter = sorted;
    value = computeGlance(
      entries: entries,
      choices: choices,
      rules: _rules,
      sorter: sorted,
      skipped: {...?skipped?.keys},
      period: periods.period,
      previousPeriod: periods.previous,
      now: now,
    );
  }

  /// One at a time, so two quick answers can't overwrite each other.
  Future<void> _queue(Future<void> Function() job) {
    final Future<void> result = _tail.then((_) => job());
    _tail = result.catchError((Object _) {});
    return result;
  }
}
