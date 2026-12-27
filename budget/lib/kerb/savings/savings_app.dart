import 'dart:async';
import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/emergency/emergency.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/food/reminders.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
import 'package:budget/kerb/payday/payday_service.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/review/data.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/savings/reserve.dart';
import 'package:budget/kerb/savings/savings_math.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/struct/notificationsGlobal.dart';
import 'package:flutter/foundation.dart';

final savings = SavingsMonitor();

class SavingsMonitor extends ChangeNotifier {
  Forecast? forecast;

  /// Commitments due this pay period; null until payday is set up.
  BillPlan? bills;
  Shortfall? shortfall;

  /// Today's figures, from the same moment as [forecast] and [bills]. Null
  /// until payday is set up.
  SafeToSpend? safe;

  /// How much of this period's planned savings has left the account, in pence.
  int moved = 0;
  Targets targets = const Targets();
  FundSettings? _fund;
  Pace _pace = const Pace(0, 0);

  /// Active pots, in memory only; null when they can't be read.
  List<MonzoPot>? potList;
  bool loadingPots = false,
      potError = false,
      loaded = false,
      notificationError = false;
  int _generation = 0;
  bool _listening = false;
  KerbStore get store => KerbStore.instance;

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// Null until he sets a target.
  FundProgress? get fund => _fund == null
      ? null
      : FundProgress(_fund!, potList, _pace, DateTime.now());

  /// The general goal. The emergency fund comes first: pot money it uses
  /// isn't counted again here.
  GoalProgress get goal => GoalProgress(
      target: targets.goal,
      other: targets.other,
      pots: potList == null
          ? null
          : potList!.fold<int>(0, (n, p) => n + p.balancePence) -
              (fund?.potsUsed ?? 0),
      by: targets.by);

  /// The selected account's pot total is held in memory only. Refresh even
  /// during the ten-minute transaction throttle when returning from Monzo.
  Future<void> refreshPots() async {
    if (!_listening) {
      monzoService.status.addListener(refreshPots);
      _listening = true;
    }
    final status = monzoService.status.value;
    if (status.phase == MonzoPhase.syncing) return;
    final generation = ++_generation;
    loadingPots = status.isConnected;
    potError = false;
    if (!status.isConnected) {
      potList = null;
      notifyListeners();
      return;
    }
    notifyListeners();
    try {
      final before = fund?.left;
      final pots = await monzoService.pots();
      if (generation == _generation) {
        potList = pots;
        // Payday reminders say how much still goes to the fund.
        if (fund?.left != before) kerbBudgetSettingsChanged.value++;
      }
    } catch (_) {
      if (generation == _generation) {
        potList = null;
        potError = true;
      }
    } finally {
      if (generation == _generation) {
        loadingPots = false;
        notifyListeners();
      }
    }
  }

  /// Called by the serialised ledger watcher on startup, resume, edits,
  /// imports, settings changes, midnight and completed syncs.
  Future<void> update(
      List<Entry> rows, FoodRules rules, Targets config, DateTime now) async {
    final settings = await PaydayStore().load();
    Forecast? next;
    BillPlan? plan;
    Shortfall? short;
    if (settings != null && settings.isConfigured) {
      final range = budgetFetchRange(settings, now);
      final listed =
          await BillsStore(store).loadTracked(now);
      final txns = await const DbKerbSources().getRange(range.union(
          DateRange(BillPlan.historyFrom(listed, range.start), range.end)));
      final period = budgetPayPeriod(settings, txns, now);
      plan = BillPlan(listed, txns, period, now);
      next = Forecast(settings, await CapsStore().loadCaps(), config.food,
          rows, rules, now, await store.getJson(choicesKey) ?? {},
          payPeriod: period,
          listed: plan,
          stillExpected:
              ((await store.getJson(_expectedKey))?['keys'] as List? ?? [])
                  .whereType<String>()
                  .toSet(),
          stopped: await store.getJson(_stoppedKey) ?? {});
      await store
          .setJson(_expectedKey, {'keys': next.expected.toList()..sort()});
      final balance = await LastBalance.load(store, now);
      if (balance != null) {
        short = plan.shortfall(balance.availablePence(txns) -
                (settings.setAside * 100).round(),
            spotted: next.spotted);
      }
    }
    _fund = await FundSettings.load(store);
    _pace = Pace.from(rows, now);
    bills = plan;
    shortfall = short;
    targets = config;
    forecast = next;
    loaded = true;
    final before = await readBalanceNotes(store, now, now);
    await store.setJson(
        reserveKey,
        next == null
            ? null
            : reserveJson(next.period,
                held: next.extraHeld,
                savings: next.current.savings,
                carried: next.carried,
                billsToday: next.paidToday,
                day: now));
    final notes = await readBalanceNotes(store, now, now);
    // Read before this began, so a move noted by the sync in between only
    // shows against what was known last time.
    final bool movedOn = notes.saved != moved;
    moved = notes.saved;
    safe = await loadSafeToSpend(
        store: store, txns: const DbKerbSources(), now: now);
    notifyListeners();
    // The home card reads these along with the balance.
    if (notes != before || movedOn) kerbBudgetSettingsChanged.value++;
    if (kIsWeb) return;
    try {
      await _reminders(next, now);
      if (notificationError) {
        notificationError = false;
        notifyListeners();
      }
    } catch (_) {
      notificationError = true;
      notifyListeners();
    }
  }

  static const _expectedKey = 'bills.expected', _stoppedKey = 'bills.stopped';

  /// He no longer pays this: stop holding money back for it. [undo] when that
  /// was a slip.
  Future<void> stopExpecting(SpottedBill s, {bool undo = false}) async {
    final stopped = await store.getJson(_stoppedKey) ?? {};
    undo
        ? stopped.remove(s.key)
        : stopped[s.key] = isoDate(clock());
    await store.setJson(_stoppedKey, stopped);
    if (undo && s.regular) {
      final keys = (await store.getJson(_expectedKey))?['keys'];
      await store.setJson(_expectedKey, {
        'keys': [if (keys is List) ...keys, s.key]
      });
    }
    kerbBudgetSettingsChanged.value++;
  }

  String? _lastSchedule;
  static const _scheduleKey = 'savings.reminders';

  Future<PayPlan?> original(String key) async {
    final raw = (await store.getJson(_scheduleKey))?[key];
    return raw is Map<String, dynamic> ? PayPlan.fromJson(raw) : null;
  }

  Future<void> _reminders(Forecast? next, DateTime now) async {
    final old = await store.getJson(_scheduleKey) ?? {};
    final reminders = ReminderSchedule(next, now, old);
    final fundLeft = fund?.left ?? 0;
    final signature = '${reminders.records}$fundLeft';
    if (_lastSchedule == signature) return;
    for (final date in reminders.cancel) {
      await flutterLocalNotificationsPlugin.cancel(_id(date));
    }
    for (final plan in reminders.future) {
      final start = plan.period.start;
      await scheduleReminder(
          _id(start),
          reminderTime(start),
          'Payday',
          paydayMessage(plan, formatGbpCompact, fundLeft: fundLeft),
          'kerbPayday/${plan.period.key}');
    }
    if (reminders.immediate case final PayPlan plan) {
      await flutterLocalNotificationsPlugin.show(
          _id(plan.period.start),
          'Payday',
          paydayMessage(plan, formatGbpCompact, fundLeft: fundLeft),
          reminderDetails,
          payload: 'kerbPayday/${plan.period.key}');
    }
    await store.setJson(_scheduleKey, reminders.records);
    _lastSchedule = signature;
  }

  int _id(DateTime d) => 82000000 + d.year * 10000 + d.month * 100 + d.day;
}
