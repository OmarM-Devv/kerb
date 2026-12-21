// Kerb: plain data classes for the parts of Monzo's API responses Kerb reads.
// Parsing is defensive: unknown or missing fields never throw.

class MonzoWhoAmI {
  const MonzoWhoAmI({required this.authenticated, this.userId});

  final bool authenticated;
  final String? userId;

  factory MonzoWhoAmI.fromJson(Map<String, dynamic> json) => MonzoWhoAmI(
        authenticated: json["authenticated"] == true,
        userId: json["user_id"] as String?,
      );
}

class MonzoAccount {
  const MonzoAccount({
    required this.id,
    required this.type,
    required this.closed,
    required this.description,
    this.created,
    this.accountNumber,
    this.ownerNames = const [],
  });

  final String id;
  final String type;
  final bool closed;
  final String description;
  final DateTime? created;
  final String? accountNumber;

  /// Account holders' names (`owners[].preferred_name`).
  final List<String> ownerNames;

  bool get isCurrentAccount => type == "uk_retail";

  /// Friendly label that does not expose the full account number.
  String get label {
    final String? n = accountNumber;
    final String suffix =
        n != null && n.length >= 4 ? " (ending ${n.substring(n.length - 4)})" : "";
    final String kind = switch (type) {
      "uk_retail" => "Current account",
      "uk_retail_joint" => "Joint account",
      _ => "Account",
    };
    return "$kind$suffix";
  }

  factory MonzoAccount.fromJson(Map<String, dynamic> json) => MonzoAccount(
        id: json["id"] as String? ?? "",
        type: json["type"] as String? ?? "",
        closed: json["closed"] == true,
        description: json["description"] as String? ?? "",
        created: _parseTime(json["created"]),
        accountNumber: json["account_number"] as String?,
        ownerNames: [
          if (json["owners"] is List)
            for (final dynamic o in json["owners"] as List)
              if (o is Map && o["preferred_name"] is String)
                o["preferred_name"] as String,
        ],
      );
}

class MonzoBalance {
  const MonzoBalance({
    required this.balancePence,
    required this.totalBalancePence,
    required this.currency,
    required this.spendTodayPence,
  });

  final int balancePence;

  /// Balance including pots.
  final int totalBalancePence;
  final String currency;
  final int spendTodayPence;

  factory MonzoBalance.fromJson(Map<String, dynamic> json) => MonzoBalance(
        balancePence: _int(json["balance"]),
        totalBalancePence: _int(json["total_balance"] ?? json["balance"]),
        currency: json["currency"] as String? ?? "GBP",
        spendTodayPence: _int(json["spend_today"]),
      );
}

class MonzoPot {
  const MonzoPot({
    required this.id,
    required this.name,
    required this.balancePence,
    required this.deleted,
  });

  final String id;
  final String name;
  final int balancePence;
  final bool deleted;

  factory MonzoPot.fromJson(Map<String, dynamic> json) => MonzoPot(
        id: json["id"] as String? ?? "",
        name: json["name"] as String? ?? "",
        balancePence: _int(json["balance"]),
        deleted: json["deleted"] == true,
      );
}

class MonzoMerchant {
  const MonzoMerchant({required this.id, required this.name, this.category});

  final String id;
  final String name;
  final String? category;

  static MonzoMerchant? fromJsonValue(dynamic value) {
    // Without expand[]=merchant Monzo returns just the merchant id string.
    if (value is! Map<String, dynamic>) return null;
    return MonzoMerchant(
      id: value["id"] as String? ?? "",
      name: (value["name"] as String? ?? "").trim(),
      category: value["category"] as String?,
    );
  }
}

class MonzoTransaction {
  const MonzoTransaction({
    required this.id,
    required this.created,
    required this.amountPence,
    required this.currency,
    required this.description,
    this.category,
    this.merchant,
    this.counterpartyName,
    this.counterpartyUserId,
    this.counterpartyAccountId,
    this.declineReason,
    this.settled,
    this.scheme,
    this.metadata = const {},
    this.includeInSpending,
  });

  final String id;
  final DateTime created;

  /// Signed, minor units (pence). Negative is money out.
  final int amountPence;
  final String currency;
  final String description;
  final String? category;
  final MonzoMerchant? merchant;
  final String? counterpartyName;
  final String? counterpartyUserId;
  final String? counterpartyAccountId;
  final String? declineReason;
  final DateTime? settled;
  final String? scheme;
  final Map<String, dynamic> metadata;
  final bool? includeInSpending;

  bool get isDeclined => declineReason != null && declineReason!.isNotEmpty;
  bool get isSettled => settled != null;

  /// Pounds, sign kept.
  double get amount => amountPence / 100;

  /// Merchant name, else counterparty name, else description.
  String get title {
    final String? m = merchant?.name;
    if (m != null && m.isNotEmpty) return m;
    final String? c = counterpartyName?.trim();
    if (c != null && c.isNotEmpty) return c;
    return description.trim();
  }

  factory MonzoTransaction.fromJson(Map<String, dynamic> json) {
    final dynamic cp = json["counterparty"];
    final Map<String, dynamic> counterparty =
        cp is Map<String, dynamic> ? cp : const {};
    final dynamic meta = json["metadata"];
    final String? decline = json["decline_reason"] as String?;
    return MonzoTransaction(
      id: json["id"] as String? ?? "",
      created: _parseTime(json["created"]) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      amountPence: _int(json["amount"]),
      currency: json["currency"] as String? ?? "GBP",
      description: json["description"] as String? ?? "",
      category: json["category"] as String?,
      merchant: MonzoMerchant.fromJsonValue(json["merchant"]),
      counterpartyName: counterparty["name"] as String? ??
          counterparty["preferred_name"] as String?,
      counterpartyUserId: counterparty["user_id"] as String?,
      counterpartyAccountId: counterparty["account_id"] as String?,
      declineReason: (decline == null || decline.isEmpty) ? null : decline,
      settled: _parseTime(json["settled"]),
      scheme: json["scheme"] as String?,
      metadata: meta is Map<String, dynamic> ? meta : const {},
      includeInSpending: json["include_in_spending"] as bool?,
    );
  }
}

DateTime? _parseTime(dynamic value) {
  if (value is! String || value.isEmpty) return null;
  return DateTime.tryParse(value)?.toUtc();
}

int _int(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}
