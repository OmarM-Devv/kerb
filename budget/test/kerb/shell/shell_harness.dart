// The app shell on Cashew's real database, held in memory.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:budget/database/tables.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/defaultPreferences.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/watchAllWallets.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
// ignore_for_file: implementation_imports
import 'package:easy_localization/src/localization.dart';
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

export '../restore/phone.dart' show whyNoSqlite;

Future<void> startShell({Map<String, dynamic> settings = const {}}) async {
  SharedPreferences.setMockInitialValues({});
  sharedPreferences = await SharedPreferences.getInstance();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  EasyLocalization.logger.enableBuildModes = [];
  await EasyLocalization.ensureInitialized();
  await initializeDateFormatting();
  // Straight from disk: the asset bundle's cache doesn't work across tests.
  Localization.load(const Locale('en'),
      translations: Translations(json.decode(
          File('assets/translations/generated/en.json').readAsStringSync())));
  appStateSettings = {
    ...await getDefaultPreferences(),
    "hasOnboarded": true,
    "font": "Avenir",
    ...settings,
  };
  packageInfoGlobal = PackageInfo(
      appName: 'Kerb', packageName: 'kerb', version: '1.0', buildNumber: '1');
  entireAppLoaded = true;
  KerbStore.instance = InMemoryKerbStore();
  database = FinanceDatabase(NativeDatabase.memory());
  int order = 0;
  for (final (String pk, String name, bool income) in [
    ("0", "Correction", false),
    ("1", "Dining", false),
    ("3", "Shopping", false),
    ("11", "Income", true),
  ]) {
    await database.into(database.categories).insert(CategoriesCompanion.insert(
        categoryPk: Value(pk),
        name: name,
        order: order++,
        income: Value(income)));
  }
  await database.into(database.wallets).insert(WalletsCompanion.insert(
      walletPk: const Value("0"),
      name: "Bank",
      order: 0,
      currency: const Value("gbp")));
}

/// A phone screen with [home] on the app's own navigator.
Widget shellApp(Widget home) => EasyLocalization(
      supportedLocales: const [Locale('en')],
      path: 'assets/translations/generated',
      fallbackLocale: const Locale('en'),
      child: Builder(
        builder: (context) => WatchAllWallets(
          child: MaterialApp(
            navigatorKey: navigatorKey,
            home: Stack(children: [
              Scaffold(body: home),
              GlobalSnackbar(key: snackbarKey),
            ]),
          ),
        ),
      ),
    );

void phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1179, 2556);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// Lets the database answer and animations run.
Future<void> settle(WidgetTester tester, [int turns = 12]) async {
  for (int i = 0; i < turns; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Clears the screen, so no database stream or timer outlives the test.
Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
  // Not awaited: closing can wait on a timer that only the next pump runs.
  await tester.runAsync(() async {
    unawaited(database.close());
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });
  await tester.pump(const Duration(seconds: 1));
}

void mockChannel(String name, Object? Function(MethodCall call) reply) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          MethodChannel(name), (MethodCall c) async => reply(c));
}
