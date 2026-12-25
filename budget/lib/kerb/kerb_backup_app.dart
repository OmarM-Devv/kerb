// Kerb: reads and writes Kerb's row in Cashew's settings table. Called from
// backupSettings() and initializeSettings() in lib/struct/settings.dart.

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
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

/// First launch after a restore. Does nothing at any other time.
Future<void> kerbFinishRestore() async {
  final KerbStore store = KerbStore.instance;
  if (!await kerbRestorePending(store)) return;
  try {
    final AppSetting? row = await (database.select(database.appSettings)
          ..where((s) => s.settingsPk.equals(kerbSettingsPk)))
        .getSingleOrNull();
    if (!await applyKerbState(store, row?.settingsJSON)) {
      await kerbMarkRestoredWithoutState(store);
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
