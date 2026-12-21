import 'dart:async';
import 'package:budget/kerb/bills/bills.dart';
import 'package:budget/kerb/bills/bills_store.dart';
import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/food/reminders.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/payday/payday_math.dart';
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
  Targets targets = const Targets();
  int? _pots;
  bool loadingPots = false,
      potError = false,
      loaded = false,
      notificationError = false;
  int _generation = 0;
  bool _listening = false;
  KerbStore get store => KerbStore.instance;
  GoalProgress get goal => GoalProgress(
      target: targets.goal, other: targets.other, pots: _pots, by: targets.by);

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
      _pots = null;
      notifyListeners();
      return;
    }
    notifyListeners();
    try {
      final pots = await monzoService.pots();
      if (generation == _generation)
        _pots = pots.fold<int>(0, (n, p) => n + p.balancePence);
    } catch (_) {
      if (generation == _generation) {
        _pots = null;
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
      final txns = await const DbKerbSources()
          .getRange(budgetFetchRange(settings, now));
      final period = budgetPayPeriod(settings, txns, now);
      plan = BillPlan(await BillsStore(store).load(), txns, period, now);
      next = Forecast(settings, await CapsStore().loadCaps(), config.food,
          rows, rules, now, await store.getJson(choicesKey) ?? {},
          payPeriod: period, listedUnpaid: plan.unpaidPence);
      final balance = await LastBalance.load(store, now);
      if (balance != null) {
        short = plan.shortfall(
            ((balance.availableNow(txns) - settings.setAside) * 100).round());
      }
    }
    bills = plan;
    shortfall = short;
    targets = config;
    forecast = next;
    loaded = true;
    notifyListeners();
    await store.setJson(
        reserveKey,
        next == null
            ? null
            : {
                'start': next.period.key,
                'end': isoDate(next.period.end),
                'held': next.extraHeld
              });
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

  String? _lastSchedule;
  static const _scheduleKey = 'savings.reminders';

  Future<PayPlan?> original(String key) async {
    final raw = (await store.getJson(_scheduleKey))?[key];
    return raw is Map<String, dynamic> ? PayPlan.fromJson(raw) : null;
  }

  Future<void> _reminders(Forecast? next, DateTime now) async {
    final old = await store.getJson(_scheduleKey) ?? {};
    final reminders = ReminderSchedule(next, now, old);
    final signature = reminders.records.toString();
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
          paydayMessage(plan, formatGbpCompact),
          'kerbPayday/${plan.period.key}');
    }
    if (reminders.immediate case final PayPlan plan) {
      await flutterLocalNotificationsPlugin.show(_id(plan.period.start),
          'Payday', paydayMessage(plan, formatGbpCompact), reminderDetails,
          payload: 'kerbPayday/${plan.period.key}');
    }
    await store.setJson(_scheduleKey, reminders.records);
    _lastSchedule = signature;
  }

  int _id(DateTime d) => 82000000 + d.year * 10000 + d.month * 100 + d.day;
}
