// Test helper: a fake Monzo API behind package:http's MockClient.
// All ids, tokens and amounts are obviously fake.

import 'dart:convert';

import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/monzo_sync.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const String fakeAccountId = "acc_FAKE0001";
const String fakeUserId = "user_FAKE0001";
const String fakeClientId = "oauth2client_FAKE";
const String fakeClientSecret = "mnzconf.FAKE-SECRET";

class FakeMonzo {
  FakeMonzo({DateTime? now}) : now = now ?? DateTime.utc(2026, 12, 10, 12);

  DateTime now;
  final List<http.Request> requests = [];

  /// whoami `authenticated`.
  bool authenticated = true;

  /// False = data endpoints return 403 forbidden.insufficient_permissions.
  bool approved = true;

  /// Approve automatically after this many whoami calls (null = never auto).
  int? approveAfterWhoamiCalls;
  int whoamiCalls = 0;

  /// Each whoami call moves the fake clock on by this much.
  Duration whoamiClockStep = Duration.zero;

  /// After the 5-minute window Monzo refuses ranges older than 90 days.
  bool rejectOlderThan90Days = false;

  /// Refresh attempts fail with 400 (refresh token dead).
  bool refreshFails = false;

  /// What /balance reports, in pence (pots excluded).
  int balancePence = 12345;

  int _tokenSerial = 0;
  String? validAccessToken;
  String? validRefreshToken;
  String validCode = "fake-auth-code";

  final List<Map<String, dynamic>> accounts = [
    {
      "id": fakeAccountId,
      "closed": false,
      "created": "2023-01-15T09:00:00.000Z",
      "description": "user_FAKE0001",
      "type": "uk_retail",
      "account_number": "00000001",
      "sort_code": "000000",
    },
    {
      "id": "acc_FAKECLOSED",
      "closed": true,
      "created": "2020-01-01T09:00:00.000Z",
      "description": "old",
      "type": "uk_prepaid",
    },
    {
      "id": "acc_FAKEJOINT",
      "closed": false,
      "created": "2024-01-01T09:00:00.000Z",
      "description": "joint",
      "type": "uk_retail_joint",
    },
  ];

  /// Ascending by created.
  final List<Map<String, dynamic>> transactions = [];

  late final MockClient client = MockClient(_handle);

  Iterable<http.Request> get gets => requests.where((r) => r.method == "GET");
  List<http.Request> requestsTo(String path) =>
      requests.where((r) => r.url.path == path).toList();

  void addTx(Map<String, dynamic> tx) {
    transactions.add(tx);
    transactions.sort((a, b) =>
        (a["created"] as String).compareTo(b["created"] as String));
  }

  Map<String, dynamic>? txById(String id) {
    for (final Map<String, dynamic> t in transactions) {
      if (t["id"] == id) return t;
    }
    return null;
  }

  Map<String, String> _issueTokens() {
    _tokenSerial++;
    validAccessToken = "fake-access-$_tokenSerial";
    validRefreshToken = "fake-refresh-$_tokenSerial";
    return {
      "access_token": validAccessToken!,
      "refresh_token": validRefreshToken!,
    };
  }

  /// Puts tokens straight into [secrets] as if already connected.
  Future<void> connect(SecretStore secrets, {Duration validFor = const Duration(hours: 6)}) async {
    final Map<String, String> t = _issueTokens();
    await secrets.write(MonzoSecretKeys.clientId, fakeClientId);
    await secrets.write(MonzoSecretKeys.clientSecret, fakeClientSecret);
    await secrets.write(MonzoSecretKeys.accessToken, t["access_token"]);
    await secrets.write(MonzoSecretKeys.refreshToken, t["refresh_token"]);
    await secrets.write(MonzoSecretKeys.expiresAt, now.add(validFor).toIso8601String());
    await secrets.write(MonzoSecretKeys.userId, fakeUserId);
  }

  /// Invalidate the current access token (as if Monzo revoked it).
  void revokeAccessToken() => validAccessToken = "revoked-${validAccessToken ?? ""}";

  http.Response _json(int status, Object body) =>
      http.Response(jsonEncode(body), status, headers: {"content-type": "application/json"});

  Future<http.Response> _handle(http.Request r) async {
    requests.add(r);
    if (r.method == "POST" && r.url.toString() == MonzoApiClient.tokenUrl) {
      final Map<String, String> f = r.bodyFields;
      if (f["client_id"] != fakeClientId || f["client_secret"] != fakeClientSecret) {
        return _json(401, {"code": "unauthorized.bad_client"});
      }
      if (f["grant_type"] == "authorization_code") {
        if (f["code"] != validCode || f["redirect_uri"] == null) {
          return _json(400, {"code": "bad_request.invalid_grant"});
        }
      } else if (f["grant_type"] == "refresh_token") {
        if (refreshFails || f["refresh_token"] != validRefreshToken) {
          return _json(400, {"code": "bad_request.invalid_grant"});
        }
      } else {
        return _json(400, {"code": "bad_request.unsupported_grant_type"});
      }
      final Map<String, String> t = _issueTokens();
      return _json(200, {
        ...t,
        "client_id": fakeClientId,
        "expires_in": 21600,
        "token_type": "Bearer",
        "user_id": fakeUserId,
      });
    }
    if (r.method != "GET" || r.url.host != "api.monzo.com") {
      return _json(405, {"code": "method_not_allowed"});
    }
    if (r.headers["Authorization"] != "Bearer $validAccessToken") {
      return _json(401, {"code": "unauthorized.bad_access_token"});
    }
    final String path = r.url.path;
    final Map<String, String> q = r.url.queryParameters;
    if (path == "/ping/whoami") {
      whoamiCalls++;
      now = now.add(whoamiClockStep);
      if (approveAfterWhoamiCalls != null && whoamiCalls >= approveAfterWhoamiCalls!) {
        approved = true;
      }
      return _json(200, {
        "authenticated": authenticated,
        "client_id": fakeClientId,
        "user_id": fakeUserId,
      });
    }
    if (!approved) {
      return _json(403, {"code": "forbidden.insufficient_permissions"});
    }
    if (path == "/accounts") return _json(200, {"accounts": accounts});
    if (path == "/balance") {
      if (q["account_id"] != fakeAccountId) return _json(400, {"code": "bad_request"});
      return _json(200, {
        "balance": balancePence,
        "total_balance": balancePence + 10000,
        "currency": "GBP",
        "spend_today": -420,
      });
    }
    if (path == "/pots") {
      return _json(200, {
        "pots": [
          {"id": "pot_FAKE1", "name": "Fake savings", "balance": 10000, "deleted": false},
          {"id": "pot_FAKE2", "name": "Old", "balance": 0, "deleted": true},
        ]
      });
    }
    if (path.startsWith("/transactions/")) {
      final Map<String, dynamic>? t = txById(path.substring("/transactions/".length));
      if (t == null) return _json(404, {"code": "not_found"});
      return _json(200, {"transaction": t});
    }
    if (path == "/transactions") {
      final int limit = int.parse(q["limit"] ?? "30");
      final String? since = q["since"];
      Iterable<Map<String, dynamic>> list = transactions;
      if (rejectOlderThan90Days) {
        final DateTime floor = now.subtract(const Duration(days: 90));
        final DateTime? s = since == null || since.startsWith("tx_")
            ? null
            : DateTime.parse(since);
        if (since == null || (s != null && s.isBefore(floor))) {
          return _json(403, {"code": "forbidden.verification_required"});
        }
      }
      final String? beforeParam = q["before"];
      final DateTime? before =
          beforeParam == null ? null : DateTime.parse(beforeParam);
      // Like real Monzo: more than about a year in one call is refused.
      if (since != null) {
        DateTime? start;
        if (since.startsWith("tx_")) {
          final Map<String, dynamic>? t = txById(since);
          if (t != null) start = DateTime.parse(t["created"] as String);
        } else {
          start = DateTime.parse(since);
        }
        if (start != null &&
            (before ?? now).difference(start) > const Duration(days: 365)) {
          return _json(400, {"code": "bad_request.invalid_time_range"});
        }
      }
      if (since != null) {
        if (since.startsWith("tx_")) {
          final int i = transactions.indexWhere((t) => t["id"] == since);
          list = transactions.skip(i + 1);
        } else {
          final DateTime s = DateTime.parse(since);
          list = transactions.where(
              (t) => !DateTime.parse(t["created"] as String).isBefore(s));
        }
      }
      if (before != null) {
        list = list.where(
            (t) => DateTime.parse(t["created"] as String).isBefore(before));
      }
      return _json(200, {"transactions": list.take(limit).toList()});
    }
    return _json(404, {"code": "not_found"});
  }
}

/// A transaction JSON in Monzo's shape.
Map<String, dynamic> fakeTx(
  String id,
  DateTime created,
  int amountPence, {
  String? merchant,
  String category = "general",
  String? declineReason,
  Map<String, dynamic>? metadata,
  String scheme = "mastercard",
  Map<String, dynamic>? counterparty,
  String? description,
  bool settled = true,
}) =>
    {
      "id": id,
      "created": created.toUtc().toIso8601String(),
      "amount": amountPence,
      "currency": "GBP",
      "description": description ?? (merchant ?? "FAKE PAYMENT").toUpperCase(),
      "category": category,
      "merchant": merchant == null
          ? null
          : {"id": "merch_${id.substring(3)}", "name": merchant, "category": category},
      if (declineReason != null) "decline_reason": declineReason,
      "metadata": metadata ?? {},
      "scheme": scheme,
      "counterparty": counterparty ?? {},
      "settled": settled ? created.add(const Duration(days: 1)).toUtc().toIso8601String() : "",
      "account_id": fakeAccountId,
    };

/// Everything wired to fakes.
class MonzoTestRig {
  MonzoTestRig({DateTime? now}) : fake = FakeMonzo(now: now) {
    api = MonzoApiClient(
      httpClient: fake.client,
      secrets: secrets,
      now: () => fake.now,
    );
    sync = MonzoSync(
      api: api,
      ledger: ledger,
      store: store,
      categoriser: MerchantCategoriser(store),
      now: () => fake.now,
    );
  }

  final FakeMonzo fake;
  final InMemorySecretStore secrets = InMemorySecretStore();
  final InMemoryKerbStore store = InMemoryKerbStore();
  final InMemoryMonzoLedger ledger = InMemoryMonzoLedger();
  late final MonzoApiClient api;
  late final MonzoSync sync;
  final List<Uri> launched = [];

  MonzoService service({
    Duration pollInterval = Duration.zero,
    Duration approvalTimeout = const Duration(minutes: 5),
  }) =>
      MonzoService(
        api: api,
        sync: sync,
        store: store,
        launcher: (url) async {
          launched.add(url);
          return true;
        },
        now: () => fake.now,
        pollInterval: pollInterval,
        approvalTimeout: approvalTimeout,
      );
}
