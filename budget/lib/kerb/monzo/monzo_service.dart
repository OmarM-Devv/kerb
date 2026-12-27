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

  /// Set when he asked for the full history again, until he has logged in
  /// (iOS may close Kerb meanwhile). Not in [MonzoSyncState], which a running
  /// sync would overwrite.
  static const String _fullHistoryKey = "monzo.fullHistoryAsked";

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
  int _generation = 0; // bumped on disconnect to cancel polling and sync
  Future<MonzoSyncResult?>? _running;
  bool _polling = false;
  bool _connecting = false; // a login has just come back
  Uri? _redirect; // the link it came back with

  static Future<bool> _launchExternal(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  // ---------------------------------------------------------------------
  // Status
  // ---------------------------------------------------------------------

  Future<MonzoStatus> refreshStatus() async {
    try {
      await sync.dropAnswered(); // also sets syncReviewsWaiting
    } catch (e) {
      debugPrint("Kerb Monzo: reviews not checked: ${_describe(e)}");
    }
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

  /// Where he creates the client ID and secret.
  Future<bool> openDeveloperSite() =>
      _open(Uri.parse("https://developers.monzo.com"));

  /// Brings up the Monzo app, where he approves Kerb.
  Future<bool> openMonzoApp() => _open(Uri.parse("monzo://"));

  Future<bool> _open(Uri url) async {
    try {
      return await _launcher(url);
    } catch (e) {
      debugPrint("Kerb Monzo: couldn't open ${url.scheme}: ${e.runtimeType}");
      return false;
    }
  }

  /// Opens auth.monzo.com in Safari. [fullHistory]: read everything again
  /// afterwards, not just what's new.
  Future<bool> connect({bool fullHistory = false}) async {
    try {
      await store.setString(_fullHistoryKey, fullHistory ? "1" : null);
      final Uri url = await api.buildAuthUrl(redirectUri: await redirectUri());
      _transient = MonzoPhase.waitingForLogin;
      _say("Enter your Monzo email in Safari, then open the email link on this phone.");
      await refreshStatus();
      final bool opened = await _open(url);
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
    // iOS hands over the link that opened Kerb twice.
    if (uri == _redirect) return false;
    _redirect = uri;
    _connecting = true; // no sync on the old login's terms from here
    try {
      try {
        await api.completeAuth(uri, redirectUri: await redirectUri());
      } catch (e) {
        debugPrint("Kerb Monzo: auth redirect failed: ${_describe(e)}");
        final bool wrongLink = e is MonzoAuthRedirectError &&
            e.reason == MonzoAuthRedirectError.wrongState;
        // The right link may still come.
        if (!wrongLink) _transient = null;
        _say(wrongLink
            ? "That login link was from an earlier try. Open the newest email "
                "from Monzo, or tap Connect to get a new one."
            : e is MonzoAuthRedirectError
                ? "Monzo didn't finish the login. Tap Connect to try again."
                : _loginFailed(e));
        await refreshStatus();
        _redirect = null; // worth another go
        return false;
      }
      await _syncEnded();
      final MonzoSyncState state = await MonzoSyncState.load(store);
      final DateTime? last = state.lastSyncAt;
      // Approving again every 90 days only needs what's new, unless some
      // payments are missing or too old for a normal sync.
      if (await store.getString(_fullHistoryKey) != null ||
          state.fullHistoryPartial ||
          last == null ||
          _now().toUtc().difference(last) > MonzoSync.incrementalLimit) {
        state.fullHistoryDone = false;
      }
      state.approvedAt = null;
      state.lastError = null;
      await state.save(store);
      await store.setString(_fullHistoryKey, null);
      _transient = null;
      unawaited(waitForApprovalAndImport());
      return true;
    } finally {
      _connecting = false;
    }
  }

  /// Waits for a sync that is under way: it holds its own copy of the state
  /// and would write it over a change made now.
  Future<void> _syncEnded() async {
    try {
      await _running;
    } catch (_) {}
  }

  /// Polls /ping/whoami (and /accounts, which stays 403 until approval)
  /// every [pollInterval] for up to [approvalTimeout]. On approval, starts
  /// the import straight away (Monzo allows >90 days only in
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
          if (gen != _generation) break;
          _transient = null;
          final MonzoSyncState state = await MonzoSyncState.load(store);
          state.approvedAt = _now().toUtc();
          await state.save(store);
          final bool full = !state.fullHistoryDone;
          _say(full
              ? "Approved. Importing your full history, keep Kerb open..."
              : "Approved. Getting your latest payments...");
          await refreshStatus();
          await (_running ??= _sync(forceFull: full)
              .whenComplete(() => _running = null));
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
  Future<MonzoSyncResult?> syncNow({bool forceFull = false}) async {
    // Refused until he approves, which would look like a lapsed login.
    if (_connecting || _polling) return null;
    return _running ??=
        _sync(forceFull: forceFull).whenComplete(() => _running = null);
  }

  Future<MonzoSyncResult?> _sync({bool forceFull = false}) async {
    final int gen = _generation;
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
    // Alongside, not after: safe to spend only waits for the slower of them.
    final Future<String?> balance = _balanceOf();
    try {
      final MonzoSyncResult r = await sync.run(forceFull: forceFull);
      _say(_summary(r));
      if (await balance != await api.secrets.read(MonzoSecretKeys.accountId)) {
        await _balanceOf(); // first sync, or another account
      }
      return r;
    } on MonzoAuthExpired {
      await _markReconnect("Monzo login expired. Tap Reconnect to log in again.");
      return null;
    } on MonzoInsufficientPermissions {
      await _markReconnect("Monzo has paused Kerb's access (it asks you to "
          "approve again about every 90 days). Tap Reconnect, then approve in the Monzo app.");
      return null;
    } catch (e) {
      debugPrint("Kerb Monzo: sync failed: ${_describe(e)}");
      _say(_syncFailed(e));
      return null;
    } finally {
      _transient = null;
      // He disconnected meanwhile: this run may have written over that.
      if (gen != _generation) await _forgetLogin();
      await refreshStatus();
    }
  }

  /// Loads the balance and returns the account it's for, or null if it
  /// couldn't: it must never fail the sync.
  Future<String?> _balanceOf() async {
    try {
      final String? id = await api.secrets.read(MonzoSecretKeys.accountId);
      return await loadBalance() == null ? null : id;
    } catch (_) {
      return null;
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
      if (_connecting || _polling || _running != null) return;
      final MonzoSyncState state = await MonzoSyncState.load(store);
      if (state.lastError == "reconnect") {
        // He may have approved again in the Monzo app: no new login needed.
        if (!await _isApproved() || _connecting || _polling) return;
        state.lastError = null;
        await state.save(store);
        await syncNow();
        return;
      }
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
    final int gen = _generation;
    final MonzoBalance b = await api.getBalance(accountId);
    if (gen != _generation) return null; // disconnected meanwhile
    _balance = b;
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
    await _syncEnded();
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
    await _forgetLogin();
    await refreshStatus();
  }

  Future<void> _forgetLogin() async {
    final MonzoSyncState state = await MonzoSyncState.load(store);
    state.approvedAt = null;
    state.accountLabel = null;
    state.lastError = null;
    // The next login may be to another account.
    state.fullHistoryDone = false;
    await state.save(store);
    _say("Disconnected. Tokens and secrets deleted from this phone.");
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

  static const String _unreachable = "Couldn't reach Monzo. Check your "
      "internet connection.";

  static String _syncFailed(Object e) => switch (e) {
        MonzoUnreachable() => "$_unreachable Kerb tries again next time you open it.",
        MonzoApiException(statusCode: 429 || >= 500) =>
          "Monzo is having problems. Kerb tries again next time you open it.",
        MonzoApiException(code: "no_open_current_account") =>
          "This Monzo login has no open current account.",
        _ => "Sync failed (${_describe(e)}). Tap Sync now to try again.",
      };

  static String _loginFailed(Object e) => switch (e) {
        MonzoUnreachable() => "$_unreachable Then tap Connect to try again.",
        MonzoApiException(statusCode: 400 || 401 || 403) =>
          "Monzo didn't accept the login. Check the client ID, secret and "
              "redirect URL match developers.monzo.com, then tap Connect.",
        _ => "Monzo login failed (${_describe(e)}). Tap Connect to try again.",
      };

  /// For logs, and the user when there's nothing better. No secrets.
  static String _describe(Object e) {
    if (e is MonzoApiException) {
      return "HTTP ${e.statusCode}${e.code == null ? "" : " ${e.code}"}";
    }
    return e.runtimeType.toString();
  }
}
