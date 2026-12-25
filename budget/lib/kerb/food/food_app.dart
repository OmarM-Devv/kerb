import 'dart:async';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/caps/cap_alerts_app.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/food/reminders.dart';
import 'package:budget/kerb/glance/glance_source.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/review/data.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:budget/kerb/shortcuts/apple_pay_channel.dart';
import 'package:flutter/foundation.dart';

const foodTagsKey = 'food.tags';
Future<FoodRules> loadRules() async => FoodRules(
    (await KerbStore.instance.getJson(foodTagsKey) ?? {}).keys.toSet());

final foodState = ValueNotifier<({FoodWeek food, Prep prep})?>(null);

/// App-wide watcher, independent of which tab is visible.
class FoodMonitor {
  Timer? _debounce, _midnight;
  StreamSubscription<void>? _changes;
  Future<void> _tail = Future.value();
  String? _scheduled;

  void changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), refresh);
  }

  Future<void> refresh() {
    if (_changes == null) {
      _changes = const DbKerbSources().changes().listen((_) => changed());
      kerbBudgetSettingsChanged.addListener(changed);
      monzoService.status.addListener(changed);
    }
    _tail = _tail.then((_) => _read()).catchError((Object e) {
      debugPrint('Kerb weekly refresh: ${e.runtimeType}');
    });
    return _tail;
  }

  Future<void> _read() async {
    final store = KerbStore.instance;
    final now = DateTime.now();
    _midnight?.cancel();
    _midnight = Timer(
        addDays(now, 1).difference(now) + const Duration(seconds: 1), refresh);
    final first = await store.getString('started');
    if (first == null) await store.setString('started', now.toIso8601String());
    final started = DateTime.tryParse(first ?? '') ?? now;
    final targets = Targets.fromJson(await store.getJson(Targets.key));
    final entries =
        await readEntries(DateTime(started.year, started.month - 12), now);
    final food = FoodWeek(
        entries, await loadRules(), now, started, targets.day, targets.food);
    final prep = Prep.fromJson(await store.getJson('prep.${food.week.key}'));
    foodState.value = (food: food, prep: prep);
    try {
      await glance.update(entries, food.rules, now);
    } catch (e) {
      debugPrint('Kerb glance refresh: ${e.runtimeType}');
    }

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        await applePayChannel.invokeMethod<void>(
            'foodSnapshot', food.snapshot());
      } catch (_) {
        debugPrint('Kerb weekly snapshot unavailable');
      }
    }
    try {
      await savings.update(entries, food.rules, targets, now);
    } catch (e) {
      debugPrint('Kerb savings refresh: ${e.runtimeType}');
    }
    await kerbCapAlerts.checkFood(food.status);
    if (kIsWeb) return;
    final key = '${nextPrepReminder(now, food.day)}:${food.spent}:${food.last}';
    if (_scheduled != key) {
      await schedulePrep(food, now);
      _scheduled = key;
    }
  }
}

final foodMonitor = FoodMonitor();
