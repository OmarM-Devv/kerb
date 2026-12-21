// Kerb: the app-wide MonzoService, wired to the iOS Keychain, a real HTTP
// client and Cashew's database. Kept apart from monzo_service.dart so the
// service itself has no Cashew imports and stays unit-testable.
//
// Entry points for the rest of the app:
//   monzoHandleAuthRedirect(uri)  kerb_links.dart, route "monzo-auth"
//   monzoSyncOnAppOpen()          kerb_startup.dart, section 2
//   monzoService                  MonzoSettingsPage
// (monzoAlreadyHasMatch() for the Apple Pay feature is in monzo_dedupe.dart.)

import 'package:budget/kerb/monzo/cashew_monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

MonzoService? _service;

MonzoService get monzoService => _service ??= _build();

/// Simulator integration tests swap in a service wired to a fake Monzo.
/// Never called by the app itself.
@visibleForTesting
set monzoServiceForTesting(MonzoService service) => _service = service;

MonzoService _build() {
  final MonzoApiClient api = MonzoApiClient(
    httpClient: http.Client(),
    secrets: KeychainSecretStore(),
  );
  return MonzoService(
    api: api,
    sync: MonzoSync(api: api, ledger: const CashewMonzoLedger()),
  );
}

/// kerb://monzo-auth?code=..&state=.. handler.
Future<bool> monzoHandleAuthRedirect(Uri uri) =>
    monzoService.handleRedirect(uri);

/// App open / resume: incremental sync, at most every 10 minutes, skipped
/// when not connected. Never throws.
Future<void> monzoSyncOnAppOpen() => monzoService.syncIfDue();
