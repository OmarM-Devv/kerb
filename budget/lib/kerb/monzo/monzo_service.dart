// Kerb: Monzo connection lifecycle, used by the settings page, the
// kerb://monzo-auth link handler and app-open sync.
//
// The app-wide instance and the entry points used by kerb_links.dart and
// kerb_startup.dart live in monzo_app.dart (which wires in Cashew's
// database); this file has no Cashew imports so it can be unit-tested.

import 'dart:async';

import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/payday/last_balance.dart';
import 'package:budget/kerb/payday/payday_store.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/own_accounts.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

/// Redirect URIs Kerb supports. The one chosen in settings must be entered
/// EXACTLY the same in the Monzo developer portal.
class MonzoRedirect {
  /// Primary: straight back into the app via the registered kerb:// scheme.
  static const String appScheme = "kerb://monzo-auth";

  /// Fallback if the portal or the email-link flow rejects custom schemes:
  /// a static page (docs/monzo-redirect/index.html, served by GitHub Pages
  /// once enabled on the fork) that forwards ?code&state to kerb://monzo-auth.
  static const String githubPages =
      "https://omarm-devv.github.io/kerb/monzo-redirect/";

  static const List<String> options = [appScheme, githubPages];
}

enum MonzoPhase {
  /// No client id / secret yet.
  notSetUp,

  /// Credentials saved, not connected.
  readyToConnect,

  /// Safari opened; waiting for the email link to bring him back.
  waitingForLogin,

  /// Token received; waiting for approval in the Monzo app.
  waitingForApproval,

  /// Approved and syncing.
  syncing,
  connected,

  /// Tokens expired or access lapsed (90-day re-approval): connect again.
  needsReconnect,
}

@immutable
class MonzoStatus {
  const MonzoStatus({
    required this.phase,
    this.accountLabel,
    this.lastSyncAt,
    this.importedCount = 0,
    this.message,
    this.fullHistoryPartial = false,
    this.balance,
    this.redirectUri = MonzoRedirect.appScheme,
  });

  final MonzoPhase phase;
  final String? accountLabel;
  final DateTime? lastSyncAt;
  final int importedCount;

  /// Short user-facing note (errors, progress). Never contains secrets or
  /// transaction details.
  final String? message;
  final bool fullHistoryPartial;
  final MonzoBalance? balance;
  final String redirectUri;

  bool get isConnected =>
      phase == MonzoPhase.connected || phase == MonzoPhase.syncing;

  MonzoStatus copyWith({
    MonzoPhase? phase,
    String? message,
    bool clearMessage = false,
    MonzoBalance? balance,
  }) =>
      MonzoStatus(
        phase: phase ?? this.phase,
        accountLabel: accountLabel,
        lastSyncAt: lastSyncAt,
        importedCount: importedCount,
        message: clearMessage ? null : (message ?? this.message),
        fullHistoryPartial: fullHistoryPartial,
        balance: balance ?? this.balance,
        redirectUri: redirectUri,
      );
}

class MonzoService {
  MonzoService({
    required this.api,
    required this.sync,
    KerbStore? store,
    Future<bool> Function(Uri url)? launcher,
    DateTime Function()? now,
    this.pollInterval = const Duration(seconds: 3),
    this.approvalTimeout = const Duration(minutes: 5),
  })  : _store = store,
        _launcher = launcher ?? _launchExternal,
        _now = now ?? DateTime.now;

  static const Duration autoSyncThrottle = Duration(minutes: 10);

  final MonzoApiClient api;
  final MonzoSync sync;
  final KerbStore? _store;
  final Future<bool> Function(Uri url) _launcher;
  final DateTime Function() _now;
  final Duration pollInterval;
  final Duration approvalTimeout;

  KerbStore get store => _store ?? KerbStore.instance;

  final ValueNotifier<MonzoStatus> status =
      ValueNotifier(const MonzoStatus(phase: MonzoPhase.notSetUp));

  MonzoPhase? _transient; // waitingForLogin / waitingForApproval / syncing
  String? _message;
  MonzoBalance? _balance;
  int _generation = 0; // bumped on disconnect to cancel polling
  Future<MonzoSyncResult?>? _running;
  bool _polling = false;

  static Future<bool> _launchExternal(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  // ---------------------------------------------------------------------
  // Status
  // ---------------------------------------------------------------------

  Future<MonzoStatus> refreshStatus() async {
    await SyncReview.load(store); // sets syncReviewsWaiting
    final MonzoSyncState state = await MonzoSyncState.load(store);
    MonzoPhase phase;
    if (!await api.hasClientCredentials()) {
      phase = MonzoPhase.notSetUp;
    } else if (_transient != null) {
      phase = _transient!;
    } else if (!await api.hasTokens()) {
      phase = state.approvedAt != null
          ? MonzoPhase.needsReconnect
          : MonzoPhase.readyToConnect;
    } else if (state.lastError == "reconnect") {
      phase = MonzoPhase.needsReconnect;
    } else if (state.approvedAt == null) {
      phase = MonzoPhase.waitingForApproval;
    } else {
      phase = MonzoPhase.connected;
    }
    final MonzoStatus s = MonzoStatus(
      phase: phase,
      accountLabel: state.accountLabel,
      lastSyncAt: state.lastSyncAt,
      importedCount: state.importedCount,
      message: _message,
      fullHistoryPartial: state.fullHistoryPartial,
      balance: _balance,
      redirectUri: state.redirectUri ?? MonzoRedirect.appScheme,
    );
    status.value = s;
    return s;
  }

  void _say(String? message) => _message = message;

  // ---------------------------------------------------------------------
  // Setup
  // ---------------------------------------------------------------------

  Future<void> saveCredentials(String clientId, String clientSecret) async {
    await api.saveClientCredentials(clientId, clientSecret);
    _say("Saved to the Keychain.");
    await refreshStatus();
  }

  Future<String> redirectUri() async =>
      (await MonzoSyncState.load(store)).redirectUri ?? MonzoRedirect.appScheme;

  Future<void> setRedirectUri(String uri) async {
    final MonzoSyncState state = await MonzoSyncState.load(store);
    state.redirectUri = uri;
    await state.save(store);
    await refreshStatus();
  }

  /// Opens auth.monzo.com in Safari.
  Future<bool> connect() async {
    try {
      final Uri url = await api.buildAuthUrl(redirectUri: await redirectUri());
      _transient = MonzoPhase.waitingForLogin;
      _say("Enter your Monzo email in Safari, then open the email link on this phone.");
      await refreshStatus();
      final bool opened = await _launcher(url);
      if (!opened) {
        _transient = null;
        _say("Couldn't open Safari.");
        await refreshStatus();
      }
      return opened;
    } on MonzoNotConfigured {
      _say("Enter your client ID and secret first.");
      await refreshStatus();
      return false;
    }
  }

  /// Called for kerb://monzo-auth?code=..&state=.. . Exchanges the code,
  /// then (in the background) waits for approval in the Monzo app and
  /// imports the full history.
  Future<bool> handleRedirect(Uri uri) async {
    try {
      await api.completeAuth(uri, redirectUri: await redirectUri());
    } catch (e) {
      debugPrint("Kerb Monzo: auth redirect failed: ${_describe(e)}");
      _transient = null;
      _say(e is MonzoAuthRedirectError
          ? "Monzo login didn't complete (${e.reason}). Tap Connect to try again."
          : "Monzo login failed (${_describe(e)}). Tap Connect to try again.");
      await refreshStatus();
      return false;
    }
    final MonzoSyncState state = await MonzoSyncState.load(store);
    state.approvedAt = null;
    state.fullHistoryDone = false;
    state.lastError = null;
    await state.save(store);
    _transient = null;
    unawaited(waitForApprovalAndImport());
    return true;
  }

  /// Polls /ping/whoami (and /accounts, which stays 403 until approval)
  /// every [pollInterval] for up to [approvalTimeout]. On approval, starts
  /// the full-history import straight away (Monzo allows >90 days only in
  /// the first 5 minutes).
  Future<bool> waitForApprovalAndImport() async {
    if (_polling) return false;
    _polling = true;
    final int gen = _generation;
    final DateTime deadline = _now().add(approvalTimeout);
    try {
      _transient = MonzoPhase.waitingForApproval;
      _say("Approve Kerb in your Monzo app (you'll get a notification).");
      await refreshStatus();
      while (gen == _generation) {
        if (await _isApproved()) {
          _transient = null;
          final MonzoSyncState state = await MonzoSyncState.load(store);
          state.approvedAt = _now().toUtc();
          state.fullHistoryDone = false;
          await state.save(store);
          _say("Approved. Importing your full history, keep Kerb open...");
          await refreshStatus();
          await syncNow(forceFull: true);
          return true;
        }
        if (!_now().isBefore(deadline)) break;
        await Future<void>.delayed(pollInterval);
      }
      if (gen == _generation) {
        _transient = null;
        _say("Still waiting for approval in the Monzo app. "
            "Approve it there, then come back to Kerb.");
        await refreshStatus();
      }
      return false;
    } on MonzoAuthExpired {
      // For example tokens left in the Keychain by an earlier install.
      _transient = null;
      await _markReconnect("Monzo login expired. Tap Connect to log in again.");
      await refreshStatus();
      return false;
    } finally {
      _polling = false;
    }
  }

  Future<bool> _isApproved() async {
    try {
      final MonzoWhoAmI who = await api.whoAmI();
      if (!who.authenticated) return false;
      await api.listAccounts(); // 403 until approved in the Monzo app
      return true;
    } on MonzoInsufficientPermissions {
      return false;
    } on MonzoAuthExpired {
      rethrow;
    } catch (e) {
      debugPrint("Kerb Monzo: approval check failed: ${_describe(e)}");
      return false;
    }
  }

  // ---------------------------------------------------------------------
  // Sync
  // ---------------------------------------------------------------------

  /// "Sync now". Single flight: concurrent calls share one run.
  Future<MonzoSyncResult?> syncNow({bool forceFull = false}) =>
      _running ??= _sync(forceFull).whenComplete(() => _running = null);

  Future<MonzoSyncResult?> _sync(bool forceFull) async {
    if (!await api.hasTokens()) {
      await refreshStatus();
      return null;
    }
    if (await kerbRestorePending(store)) {
      _say("Close and reopen Kerb to finish restoring your backup.");
      await refreshStatus();
      return null;
    }
    _transient = MonzoPhase.syncing;
    await refreshStatus();
    try {
      final MonzoSyncResult r = await sync.run(forceFull: forceFull);
      _say(_summary(r));
      try {
        await loadBalance();
      } catch (_) {}
      return r;
    } on MonzoAuthExpired {
      await _markReconnect("Monzo login expired. Tap Connect to log in again.");
      return null;
    } on MonzoInsufficientPermissions {
      await _markReconnect("Monzo has paused Kerb's access (it needs "
          "re-approving about every 90 days). Tap Connect, then approve in the Monzo app.");
      return null;
    } catch (e) {
      debugPrint("Kerb Monzo: sync failed: ${_describe(e)}");
      _say("Sync failed (${_describe(e)}). Try again later.");
      return null;
    } finally {
      _transient = null;
      await refreshStatus();
    }
  }

  Future<MonzoSyncResult> importStatement(List<MonzoTransaction> rows) async {
    if (_polling || _running!=null) throw StateError('Sync in progress');
    if (await kerbRestorePending(store)) throw StateError('Restore pending');
    final job = sync.importStatement(rows);
    _running = job;
    try {
      return await job;
    } finally {
      _running = null;
    }
  }

  Future<void> _markReconnect(String message) async {
    final MonzoSyncState state = await MonzoSyncState.load(store);
    state.lastError = "reconnect";
    await state.save(store);
    _say(message);
  }

  /// App open / resume. Throttled; never throws.
  Future<void> syncIfDue() async {
    try {
      if (!await api.hasTokens()) return;
      if (_polling || _running != null) return;
      final MonzoSyncState state = await MonzoSyncState.load(store);
      if (state.lastError == "reconnect") return;
      if (state.approvedAt == null) {
        // Approved in the Monzo app while Kerb was closed or suspended?
        unawaited(waitForApprovalAndImport());
        return;
      }
      final DateTime? last = state.lastSyncAt;
      if (last != null && _now().toUtc().difference(last) < autoSyncThrottle) {
        return;
      }
      await syncNow();
    } catch (e) {
      debugPrint("Kerb Monzo: auto sync skipped: ${_describe(e)}");
    }
  }

  Future<MonzoBalance?> loadBalance() async {
    final String? accountId = await api.secrets.read(MonzoSecretKeys.accountId);
    if (accountId == null) return null;
    _balance = await api.getBalance(accountId);
    // Kerb: safe to spend never exceeds what's in the account.
    await LastBalance.save(store, _balance!.balancePence, _now());
    kerbBudgetSettingsChanged.value++;
    status.value = status.value.copyWith(balance: _balance);
    return _balance;
  }

  Future<List<MonzoAccount>> currentAccounts() => sync.currentAccounts();

  /// Payees he marked as his own accounts at other banks.
  Future<List<String>> ownPayees() => OwnAccounts.loadPayees(store);

  /// Saves the list; the next sync re-files matching transactions.
  Future<void> setOwnPayees(List<String> payees) =>
      OwnAccounts.savePayees(store, payees);

  Future<void> chooseAccount(MonzoAccount account) async {
    await sync.chooseAccount(account);
    _balance = null;
    await refreshStatus();
  }

  /// Payments Kerb wasn't sure about, for him to check.
  Future<List<SyncReview>> reviews() => SyncReview.load(store);
  Future<void> confirmReview(SyncReview r) => sync.confirmMatch(r);
  Future<void> splitReview(SyncReview r) => sync.splitMatch(r);

  Future<List<MonzoPot>> pots() async {
    final String? accountId = await api.secrets.read(MonzoSecretKeys.accountId);
    if (accountId == null) return const [];
    return (await api.listPots(accountId)).where((p) => !p.deleted).toList();
  }

  /// Deletes every Monzo token and secret from the Keychain. Imported
  /// transactions (and the id mapping, so reconnecting doesn't duplicate
  /// them) are kept. No call is made to Monzo.
  Future<void> disconnect() async {
    _generation++;
    _transient = null;
    _balance = null;
    await api.forgetAll();
    final MonzoSyncState state = await MonzoSyncState.load(store);
    state.approvedAt = null;
    state.accountLabel = null;
    state.lastError = null;
    await state.save(store);
    _say("Disconnected. Tokens and secrets deleted from this phone.");
    await refreshStatus();
  }

  static String _summary(MonzoSyncResult r) {
    final List<String> parts = [
      if (r.inserted > 0) "${r.inserted} new",
      if (r.linked > 0) "${r.linked} matched to Apple Pay",
      if (r.updated > 0) "${r.updated} updated",
    ];
    final String body = parts.isEmpty ? "Up to date" : parts.join(", ");
    return r.partial && !r.fullHistory
        ? "$body. Only the last 90 days were available."
        : "$body.";
  }

  static String _describe(Object e) {
    if (e is MonzoApiException) {
      return "HTTP ${e.statusCode}${e.code == null ? "" : " ${e.code}"}";
    }
    if (e is http.ClientException ||
        e.runtimeType.toString() == "SocketException") {
      return "network error";
    }
    return e.runtimeType.toString();
  }
}
