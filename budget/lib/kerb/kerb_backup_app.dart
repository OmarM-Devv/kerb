// Kerb: reads and writes Kerb's row in Cashew's settings table. Called from
// backupSettings() and initializeSettings() in lib/struct/settings.dart.

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/shortcuts/apple_pay_app.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:flutter/foundation.dart';

/// Copies Kerb's state into the database, just before it's backed up.
Future<void> kerbSaveStateForBackup() async {
  await database.createOrUpdateSettings(AppSetting(
    settingsPk: kerbSettingsPk,
    settingsJSON: await encodeKerbState(KerbStore.instance),
    dateUpdated: DateTime.now(),
  ));
}

/// As Kerb opens, before anything is shown: finishes a restore, then brings an
/// older database's categories in line with Monzo's.
Future<void> kerbFinishRestore() async {
  await _finishRestore();
  final KerbStore store = KerbStore.instance;
  if (await kerbRestorePending(store)) return;
  try {
    await monzoService.sync.useMonzoCategories();
  } catch (e) {
    debugPrint("Kerb: categories not matched: ${e.runtimeType}");
  }
}

/// First launch after a restore. Does nothing at any other time.
Future<void> _finishRestore() async {
  final KerbStore store = KerbStore.instance;
  if (!await kerbRestorePending(store)) return;
  try {
    final AppSetting? row = await (database.select(database.appSettings)
          ..where((s) => s.settingsPk.equals(kerbSettingsPk)))
        .getSingleOrNull();
    if (!await applyKerbState(store, row?.settingsJSON)) {
      await kerbMarkRestoredWithoutState(store);
      await store.setString(MonzoSync.categoriesKey, null);
    }
    await kerbClearRestorePending(store);
  } catch (e) {
    // An unreadable database: Cashew asks for another backup. Until then the
    // restore stays pending, so nothing syncs against it.
    debugPrint("Kerb: restore not finished: ${e.runtimeType}");
    return;
  }
  await kerbLogDeferredTaps();
}
