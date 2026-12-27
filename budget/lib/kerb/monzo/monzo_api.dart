// Kerb: READ-ONLY Monzo Developer API client (https://docs.monzo.com).
//
// Rules (enforced by test/kerb/monzo/read_only_test.dart):
//   * every data call goes through [_get], which only ever issues HTTP GET;
//   * the ONLY non-GET request is the OAuth token call in [_tokenRequest]
//     (authorization_code exchange and refresh_token), to
//     https://api.monzo.com/oauth2/token;
//   * nothing that moves money or writes to Monzo exists here: no pot
//     transfers, feed items, annotations, attachments, receipts, webhooks,
//     and no logout call (logging out = deleting local tokens).
//
// Never log tokens, secrets, response bodies or transaction details; only
// status codes and Monzo error codes.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:budget/kerb/task_lock.dart';
import 'package:http/http.dart' as http;

class MonzoApiException implements Exception {
  const MonzoApiException(this.statusCode, [this.code]);

  final int statusCode;

  /// Monzo's error code, e.g. "forbidden.insufficient_permissions".
  final String? code;

  @override
  String toString() => "MonzoApiException($statusCode${code == null ? "" : ", $code"})";
}

/// 403: the token is valid but Monzo has not granted it access yet (waiting
/// for approval in the Monzo app) or the 90-day approval has lapsed.
class MonzoInsufficientPermissions extends MonzoApiException {
  const MonzoInsufficientPermissions(super.statusCode, [super.code]);
}

/// No usable tokens: never connected, or the refresh token was rejected.
/// The user has to connect again.
class MonzoAuthExpired extends MonzoApiException {
  const MonzoAuthExpired([int statusCode = 401, String? code])
      : super(statusCode, code);
}

/// Client id / secret not entered yet.
class MonzoNotConfigured implements Exception {
  const MonzoNotConfigured();
  @override
  String toString() => "MonzoNotConfigured";
}

/// No answer from Monzo: offline, a dropped connection or a timeout.
class MonzoUnreachable implements Exception {
  const MonzoUnreachable();
  @override
  String toString() => "MonzoUnreachable";
}

/// The redirect did not carry the `state` Kerb sent (or carried an error).
class MonzoAuthRedirectError implements Exception {
  const MonzoAuthRedirectError(this.reason);

  /// The state didn't match: an older link, or one Monzo didn't send.
  static const String wrongState = "state mismatch";
  final String reason;
  @override
  String toString() => "MonzoAuthRedirectError($reason)";
}

class MonzoApiClient {
  MonzoApiClient({
    required http.Client httpClient,
    required SecretStore secrets,
    DateTime Function()? now,
    Random? random,
    this.requestTimeout = const Duration(seconds: 20),
    this.tokenTimeout = const Duration(minutes: 2),
    this.retryDelays = const [Duration(seconds: 1), Duration(seconds: 2)],
  })  : _http = httpClient,
        _secrets = secrets,
        _now = now ?? DateTime.now,
        _random = random ?? Random.secure();

  static const String apiBase = "https://api.monzo.com";
  static const String authBase = "https://auth.monzo.com/";
  static const String tokenUrl = "https://api.monzo.com/oauth2/token";

  /// Refresh this long before the access token expires.
  static const Duration refreshMargin = Duration(minutes: 2);

  /// Without a limit, a stalled connection would hold up every later sync.
  final Duration requestTimeout;

  /// Longer, because a late reply still carries the only valid refresh token.
  final Duration tokenTimeout;

  /// Waits before trying a request again.
  final List<Duration> retryDelays;

  final http.Client _http;
  final SecretStore _secrets;
  final DateTime Function() _now;
  final Random _random;
  Future<void>? _refreshing;

  /// Saving, replacing and forgetting tokens, one at a time.
  final TaskLock _tokens = TaskLock();

  SecretStore get secrets => _secrets;

  // ---------------------------------------------------------------------
  // Credentials and tokens
  // ---------------------------------------------------------------------

  Future<void> saveClientCredentials(String clientId, String clientSecret) async {
    await _secrets.write(MonzoSecretKeys.clientId, clientId.trim());
    await _secrets.write(MonzoSecretKeys.clientSecret, clientSecret.trim());
  }

  Future<bool> hasClientCredentials() async {
    final String? id = await _secrets.read(MonzoSecretKeys.clientId);
    final String? secret = await _secrets.read(MonzoSecretKeys.clientSecret);
    return (id?.isNotEmpty ?? false) && (secret?.isNotEmpty ?? false);
  }

  Future<String?> clientId() => _secrets.read(MonzoSecretKeys.clientId);

  Future<bool> hasTokens() async =>
      (await _secrets.read(MonzoSecretKeys.accessToken))?.isNotEmpty ?? false;

  Future<String?> userId() => _secrets.read(MonzoSecretKeys.userId);

  /// Deletes tokens (keeps the client id and secret).
  Future<void> forgetTokens() =>
      _tokens.run(() => _secrets.removeAll(MonzoSecretKeys.tokenKeys));

  /// Deletes everything Kerb keeps in the Keychain for Monzo.
  Future<void> forgetAll() =>
      _tokens.run(() => _secrets.removeAll(MonzoSecretKeys.all));

  // ---------------------------------------------------------------------
  // OAuth
  // ---------------------------------------------------------------------

  /// Builds the auth.monzo.com URL and persists a fresh random `state`.
  Future<Uri> buildAuthUrl({required String redirectUri}) async {
    final String? id = await _secrets.read(MonzoSecretKeys.clientId);
    if (id == null || id.isEmpty) throw const MonzoNotConfigured();
    final String state = _randomState();
    await _secrets.write(MonzoSecretKeys.oauthState, state);
    return Uri.parse(authBase).replace(queryParameters: {
      "client_id": id,
      "redirect_uri": redirectUri,
      "response_type": "code",
      "state": state,
    });
  }

  /// Handles kerb://monzo-auth?code=..&state=.. : checks `state`, then
  /// exchanges the code for tokens. [redirectUri] must be exactly the one
  /// used in [buildAuthUrl] (and registered in the Monzo developer portal).
  Future<void> completeAuth(Uri redirect, {required String redirectUri}) async {
    final Map<String, String> q = redirect.queryParameters;
    final String? expected = await _secrets.read(MonzoSecretKeys.oauthState);
    // First, whatever the link says: any web page can open a kerb:// link.
    final String? state = q["state"];
    if (expected == null || state == null || !_constantTimeEquals(state, expected)) {
      throw const MonzoAuthRedirectError(MonzoAuthRedirectError.wrongState);
    }
    if (q["error"] != null) throw const MonzoAuthRedirectError("refused");
    final String? code = q["code"];
    if (code == null || code.isEmpty) {
      throw const MonzoAuthRedirectError("missing code");
    }
    // The state is single use.
    await _secrets.write(MonzoSecretKeys.oauthState, null);
    final String? id = await _secrets.read(MonzoSecretKeys.clientId);
    final String? secret = await _secrets.read(MonzoSecretKeys.clientSecret);
    if (id == null || secret == null) throw const MonzoNotConfigured();
    await _tokenRequest(
      {
        "grant_type": "authorization_code",
        "client_id": id,
        "client_secret": secret,
        "redirect_uri": redirectUri,
        "code": code,
      },
      timeout: requestTimeout,
      // Not if he disconnected meanwhile.
      stillWanted: () async =>
          await _secrets.read(MonzoSecretKeys.clientId) == id,
    );
  }

  /// Exchanges the refresh token for a new access token. Monzo refresh
  /// tokens are single use; the response carries a new one.
  Future<void> refresh() {
    // Single flight: concurrent callers share one refresh. A caller stops
    // waiting after a while, but a late reply is still saved.
    final Future<void> job =
        _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);
    return job.timeout(requestTimeout,
        onTimeout: () => throw const MonzoUnreachable());
  }

  Future<void> _doRefresh() async {
    final String? refreshToken = await _secrets.read(MonzoSecretKeys.refreshToken);
    final String? id = await _secrets.read(MonzoSecretKeys.clientId);
    final String? secret = await _secrets.read(MonzoSecretKeys.clientSecret);
    if (refreshToken == null || refreshToken.isEmpty || id == null || secret == null) {
      throw const MonzoAuthExpired();
    }
    // He may disconnect or log in again before the reply: it's then about
    // the old login and must not touch the new one.
    Future<bool> current() async =>
        await _secrets.read(MonzoSecretKeys.refreshToken) == refreshToken;
    try {
      await _tokenRequest({
        "grant_type": "refresh_token",
        "client_id": id,
        "client_secret": secret,
        "refresh_token": refreshToken,
      }, timeout: tokenTimeout, stillWanted: current);
    } on MonzoApiException catch (e) {
      if (e.statusCode == 400 || e.statusCode == 401) {
        final bool dead = await _tokens.run(() async {
          if (!await current()) return false;
          // Refresh token rejected: it is dead, the user must connect again.
          await _secrets.removeAll([
            MonzoSecretKeys.accessToken,
            MonzoSecretKeys.refreshToken,
            MonzoSecretKeys.expiresAt,
          ]);
          return true;
        });
        if (dead) throw MonzoAuthExpired(e.statusCode, e.code);
        return;
      }
      rethrow;
    }
  }

  /// The one and only non-GET call to Monzo. POST to /oauth2/token. The reply
  /// is dropped unless [stillWanted].
  Future<void> _tokenRequest(
    Map<String, String> form, {
    required Duration timeout,
    required Future<bool> Function() stillWanted,
  }) async {
    final http.Response res = await _send(
        () => _http.post(Uri.parse(tokenUrl), body: form), // kerb-monzo-allowed-post: OAuth token endpoint only
        timeout);
    if (res.statusCode != 200) {
      throw MonzoApiException(res.statusCode, _errorCode(res));
    }
    final dynamic json = _json(res);
    if (json is! Map<String, dynamic> || json["access_token"] is! String) {
      throw MonzoApiException(res.statusCode, "bad_token_response");
    }
    final int expiresIn = (json["expires_in"] as num?)?.toInt() ?? 21600;
    final String? newRefresh = json["refresh_token"] as String?;
    final String? user = json["user_id"] as String?;
    await _tokens.run(() async {
      if (!await stillWanted()) return;
      // The refresh token first: the old one is dead, so if iOS closes Kerb
      // halfway, only this one can renew the login.
      if (newRefresh != null && newRefresh.isNotEmpty) {
        await _secrets.write(MonzoSecretKeys.refreshToken, newRefresh);
      }
      await _secrets.write(MonzoSecretKeys.accessToken, json["access_token"] as String);
      await _secrets.write(
        MonzoSecretKeys.expiresAt,
        _now().toUtc().add(Duration(seconds: expiresIn)).toIso8601String(),
      );
      if (user != null && user.isNotEmpty) {
        await _secrets.write(MonzoSecretKeys.userId, user);
      }
    });
  }

  Future<String> _validAccessToken() async {
    final String? token = await _secrets.read(MonzoSecretKeys.accessToken);
    if (token == null || token.isEmpty) throw const MonzoAuthExpired();
    final DateTime? expiresAt =
        DateTime.tryParse(await _secrets.read(MonzoSecretKeys.expiresAt) ?? "");
    final bool hasRefresh =
        (await _secrets.read(MonzoSecretKeys.refreshToken))?.isNotEmpty ?? false;
    if (expiresAt != null &&
        hasRefresh &&
        _now().toUtc().isAfter(expiresAt.subtract(refreshMargin))) {
      await refresh();
      final String? renewed = await _secrets.read(MonzoSecretKeys.accessToken);
      if (renewed == null || renewed.isEmpty) throw const MonzoAuthExpired();
      return renewed;
    }
    return token;
  }

  // ---------------------------------------------------------------------
  // The single read path
  // ---------------------------------------------------------------------

  /// Every Monzo data call goes through here, and it only does GET.
  /// Refreshes before expiry and retries once on 401.
  Future<Map<String, dynamic>> _get(String path,
      [Map<String, dynamic>? query]) async {
    final Uri uri = Uri.parse(apiBase + path).replace(
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
    String token = await _validAccessToken();
    http.Response res = await _send(
        () => _http.get(uri, headers: _bearer(token)), requestTimeout);
    if (res.statusCode == 401) {
      // Unless another request has renewed it: a second refresh would end
      // the login that one is using.
      if (await _secrets.read(MonzoSecretKeys.accessToken) == token) {
        await refresh();
      }
      token = await _validAccessToken();
      res = await _send(
          () => _http.get(uri, headers: _bearer(token)), requestTimeout);
    }
    if (res.statusCode == 200) {
      final dynamic json = _json(res);
      if (json is Map<String, dynamic>) return json;
      throw MonzoApiException(res.statusCode, "bad_json");
    }
    final String? code = _errorCode(res);
    if (res.statusCode == 401) throw MonzoAuthExpired(401, code);
    if (res.statusCode == 403) throw MonzoInsufficientPermissions(403, code);
    throw MonzoApiException(res.statusCode, code);
  }

  static Map<String, String> _bearer(String token) =>
      {"Authorization": "Bearer $token"};

  /// Sends a request, trying again when the connection drops (common just
  /// after iOS wakes the app) or Monzo is busy: one blip must not cost the
  /// five minutes in which the full history can be read.
  Future<http.Response> _send(
      Future<http.Response> Function() request, Duration timeout) async {
    for (int tries = 0;; tries++) {
      final bool last = tries >= retryDelays.length;
      Duration wait = last ? Duration.zero : retryDelays[tries];
      try {
        final http.Response res = await request().timeout(timeout);
        if (last || !const {429, 500, 502, 503, 504}.contains(res.statusCode)) {
          return res;
        }
        final int? asked = int.tryParse(res.headers["retry-after"] ?? "");
        if (asked != null && asked > wait.inSeconds) {
          if (asked > 10) return res; // too long to keep him waiting
          wait = Duration(seconds: asked);
        }
      } on Exception {
        // Never passed on as it is: it can hold the address asked for.
        if (last) throw const MonzoUnreachable();
      }
      await Future<void>.delayed(wait);
    }
  }

  // ---------------------------------------------------------------------
  // Endpoints (all GET)
  // ---------------------------------------------------------------------

  Future<MonzoWhoAmI> whoAmI() async =>
      MonzoWhoAmI.fromJson(await _get("/ping/whoami"));

  Future<List<MonzoAccount>> listAccounts() async {
    final Map<String, dynamic> json = await _get("/accounts");
    return _list(json["accounts"]).map(MonzoAccount.fromJson).toList();
  }

  Future<MonzoBalance> getBalance(String accountId) async =>
      MonzoBalance.fromJson(await _get("/balance", {"account_id": accountId}));

  Future<List<MonzoPot>> listPots(String accountId) async {
    final Map<String, dynamic> json =
        await _get("/pots", {"current_account_id": accountId});
    return _list(json["pots"]).map(MonzoPot.fromJson).toList();
  }

  Future<MonzoTransaction> getTransaction(String transactionId) async {
    final Map<String, dynamic> json = await _get(
      "/transactions/${Uri.encodeComponent(transactionId)}",
      {"expand[]": ["merchant"]},
    );
    final dynamic t = json["transaction"];
    if (t is! Map<String, dynamic>) throw const MonzoApiException(200, "bad_json");
    return MonzoTransaction.fromJson(t);
  }

  /// One page of transactions. [since] is an RFC 3339 timestamp or a
  /// transaction id (Monzo returns transactions after it).
  Future<List<MonzoTransaction>> listTransactionsPage(
    String accountId, {
    String? since,
    String? before,
    int limit = 100,
  }) async {
    final Map<String, dynamic> json = await _get("/transactions", {
      "account_id": accountId,
      if (since != null) "since": since,
      if (before != null) "before": before,
      "limit": "$limit",
      "expand[]": ["merchant"],
    });
    return _list(json["transactions"]).map(MonzoTransaction.fromJson).toList();
  }

  /// Monzo returns 400 bad_request.invalid_time_range when one request spans
  /// more than about a year, so history is walked forwards in windows of
  /// this size, each bounded by `before`.
  static const Duration transactionWindow = Duration(days: 30);

  /// Used when the account's creation date is unknown. Monzo launched in 2015.
  static final DateTime earliestHistory = DateTime.utc(2015, 1, 1);

  /// All transactions after [since] (or from [earliestHistory] when null).
  /// Walks forwards in [transactionWindow] slices. Inside each slice it pages
  /// with limit=100, passing the last id as `since` and the slice end as
  /// `before`. The last slice has no `before`, so nothing created just now is
  /// missed, unless it should stop at [until]. [onPage] is called with each page as it arrives.
  Future<int> forEachTransactionPage(
    String accountId, {
    DateTime? since,
    DateTime? until,
    required Future<void> Function(List<MonzoTransaction> page) onPage,
    int pageSize = 100,
    int maxPages = 5000,
  }) async {
    final DateTime now = _now().toUtc();
    DateTime windowStart = (since ?? earliestHistory).toUtc();
    int total = 0;
    int pages = 0;
    final Set<String> seenIds = {};
    while (pages < maxPages) {
      final DateTime windowEnd = windowStart.add(transactionWindow);
      final bool last = !windowEnd.isBefore(until ?? now);
      final String? before =
          last ? (until == null ? null : rfc3339(until)) : rfc3339(windowEnd);
      // A second's overlap with the window before: Monzo doesn't say whether a
      // payment made exactly on an edge is in either. Repeats are dropped by id.
      String cursor = rfc3339(pages == 0
          ? windowStart
          : windowStart.subtract(const Duration(seconds: 1)));
      final Set<String> seenCursors = {};
      while (pages < maxPages) {
        final List<MonzoTransaction> page = await listTransactionsPage(
            accountId,
            since: cursor,
            before: before,
            limit: pageSize);
        pages++;
        // Never hand a duplicate on.
        final List<MonzoTransaction> fresh =
            page.where((t) => seenIds.add(t.id)).toList();
        fresh.sort((a, b) => a.created.compareTo(b.created));
        if (fresh.isNotEmpty) {
          await onPage(fresh);
          total += fresh.length;
        }
        if (page.length < pageSize) break;
        page.sort((a, b) => a.created.compareTo(b.created));
        final String next = page.last.id;
        if (!seenCursors.add(next)) break; // defensive: no progress
        cursor = next;
      }
      if (last) break;
      windowStart = windowEnd;
    }
    return total;
  }

  // ---------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------

  static String rfc3339(DateTime t) {
    final DateTime u = t.toUtc();
    final DateTime whole = DateTime.utc(u.year, u.month, u.day, u.hour, u.minute, u.second);
    return whole.toIso8601String().replaceAll(".000", "");
  }

  String _randomState() {
    final List<int> bytes = List<int>.generate(24, (_) => _random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll("=", "");
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// JSON is UTF-8. `res.body` guesses Latin-1 when Monzo doesn't say, which
  /// garbles names like "Café". Null if it isn't JSON.
  static dynamic _json(http.Response res) {
    try {
      return jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
    } on FormatException {
      return null;
    }
  }

  static String? _errorCode(http.Response res) {
    try {
      final dynamic json = _json(res);
      if (json is Map<String, dynamic>) {
        final dynamic code = json["code"] ?? json["error"];
        if (code is String) return code;
      }
    } catch (_) {}
    return null;
  }

  static Iterable<Map<String, dynamic>> _list(dynamic value) =>
      value is List ? value.whereType<Map<String, dynamic>>() : const [];
}
