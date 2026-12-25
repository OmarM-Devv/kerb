// Kerb: the narrow slice of Cashew's database that Monzo sync needs.
//
// Sync logic talks to [MonzoLedger] only, so it is unit-tested with
// [InMemoryMonzoLedger]; the app uses CashewMonzoLedger
// (cashew_monzo_ledger.dart), which writes through Cashew's drift database.
// The DB schema is not changed: the Monzo id <-> transaction mapping lives in
// KerbStore (see monzo_state.dart).

class LedgerCategory {
  const LedgerCategory({required this.pk, required this.income});
  final String pk;
  final bool income;
}

/// Where a row came from.
enum RowKind { monzo, applePay, manual }

class LedgerTransaction {
  const LedgerTransaction({
    required this.pk,
    required this.name,
    required this.amount,
    required this.date,
    required this.categoryPk,
    required this.walletPk,
    this.card = "",
    this.kind = RowKind.manual,
    this.modified,
  });

  final String pk;
  final String name;

  /// Signed pounds, negative = spending.
  final double amount;
  final DateTime date;
  final String categoryPk;
  final String walletPk;

  /// Card an Apple Pay tap was made with, "" when unknown.
  final String card;
  final RowKind kind;

  /// When the app last saved the row, if known.
  final DateTime? modified;

  int get pence => (amount * 100).round();

  LedgerTransaction copyWith({
    String? name,
    double? amount,
    DateTime? date,
    String? categoryPk,
    String? walletPk,
    RowKind? kind,
    DateTime? modified,
  }) =>
      LedgerTransaction(
        pk: pk,
        name: name ?? this.name,
        amount: amount ?? this.amount,
        date: date ?? this.date,
        categoryPk: categoryPk ?? this.categoryPk,
        walletPk: walletPk ?? this.walletPk,
        card: card,
        kind: kind ?? this.kind,
        modified: modified ?? this.modified,
      );
}

abstract class MonzoLedger {
  /// Returns the pk of the GBP wallet named "Monzo", creating it if missing.
  /// [knownWalletPk] (from a previous sync) is reused while it still exists,
  /// so renaming the wallet in the app does not create a second one.
  Future<String> ensureMonzoWallet({String? knownWalletPk});

  /// Main (non-sub) categories, in display order.
  Future<List<LedgerCategory>> mainCategories();

  /// Returns the pk of the expense category named [name], creating it if
  /// missing. [knownPk] (from a previous sync) is reused while it still
  /// exists, so renaming it in the app does not create a second one.
  Future<String> ensureExpenseCategory(String name, String iconName,
      {String? knownPk});

  /// Pk of Cashew's balance-correction category (created if missing). Kerb
  /// files moves between his own accounts there; budgets ignore it.
  Future<String> ensureOwnTransferCategory();

  /// Moves an existing transaction to [categoryPk]. Returns false if missing.
  Future<bool> setCategory(String pk, String categoryPk);

  /// Inserts a Monzo-sourced transaction and returns its pk.
  Future<String> insertTransaction({
    required String name,
    required double amount,
    required DateTime date,
    required String categoryPk,
    required String walletPk,
  });

  /// Updates the amount (and income flag) of an existing transaction.
  /// Returns false if it no longer exists.
  Future<bool> updateAmount(String pk, double amount);

  /// Moves an existing transaction into [walletPk]. Returns false if missing.
  Future<bool> moveToWallet(String pk, String walletPk);

  /// Everything dated between [start] and [end] that a Monzo payment could
  /// already be: earlier imports, Apple Pay taps and payments he typed in.
  Future<List<LedgerTransaction>> rowsBetween(DateTime start, DateTime end);

  /// Renames and re-dates a row. Only for one Kerb imported itself.
  Future<void> relabel(String pk, String name, DateTime date);

  /// Date of the earliest Monzo import in the app, or null if there is none.
  Future<DateTime?> firstImportDate();

  /// The transaction as it is in the app now, or null if missing.
  Future<LedgerTransaction?> find(String pk);

  /// Which of [pks] were deleted in the app (as opposed to never having been
  /// in this database, e.g. after restoring an older backup).
  Future<Set<String>> deletedInApp(Iterable<String> pks);

  /// True when the app's list of deletions is full, so older ones may have
  /// dropped off it.
  Future<bool> deletionsForgotten();

  /// When he last deleted a transaction that isn't one of [known].
  Future<DateTime?> lastDeletionExcept(Set<String> known);

  /// Current categoryFk for each pk that still exists (deleted ones are
  /// simply absent from the result).
  Future<Map<String, String>> currentCategories(Iterable<String> pks);
}

/// In-memory ledger for tests.
class InMemoryMonzoLedger implements MonzoLedger {
  InMemoryMonzoLedger({List<LedgerCategory>? categories})
      : categories = [
          ...categories ??
            const [
              LedgerCategory(pk: "1", income: false),
              LedgerCategory(pk: "2", income: false),
              LedgerCategory(pk: "3", income: false),
              LedgerCategory(pk: "4", income: false),
              LedgerCategory(pk: "5", income: false),
              LedgerCategory(pk: "6", income: false),
              LedgerCategory(pk: "11", income: true),
            ],
        ];

  final List<LedgerCategory> categories;
  final Map<String, String> categoryNames = {};
  final Map<String, LedgerTransaction> transactions = {};

  /// pk -> when it was deleted.
  final Map<String, DateTime> deletedPks = {};
  final Map<String, String> wallets = {};
  int _next = 1;

  /// Deletes like the app does: Cashew logs every deletion.
  void deleteInApp(String pk) {
    transactions.remove(pk);
    deletedPks[pk] = DateTime.now();
  }

  void addApplePay(LedgerTransaction t) {
    transactions[t.pk] = t.copyWith(kind: RowKind.applePay);
  }

  @override
  Future<String> ensureMonzoWallet({String? knownWalletPk}) async {
    if (knownWalletPk != null && wallets.containsKey(knownWalletPk)) {
      return knownWalletPk;
    }
    for (final MapEntry<String, String> w in wallets.entries) {
      if (w.value == "Monzo") return w.key;
    }
    final String pk = "wallet-${_next++}";
    wallets[pk] = "Monzo";
    return pk;
  }

  @override
  Future<List<LedgerCategory>> mainCategories() async => categories;

  bool hasOwnTransferCategory = false;

  @override
  Future<String> ensureOwnTransferCategory() async {
    hasOwnTransferCategory = true;
    return "0";
  }

  @override
  Future<bool> setCategory(String pk, String categoryPk) async {
    // No await before the write, so tests may call it without awaiting.
    final LedgerTransaction? t = transactions[pk];
    if (t == null) return false;
    transactions[pk] = t.copyWith(categoryPk: categoryPk);
    return true;
  }

  @override
  Future<String> ensureExpenseCategory(String name, String iconName,
      {String? knownPk}) async {
    if (knownPk != null && categories.any((c) => c.pk == knownPk)) {
      return knownPk;
    }
    for (final MapEntry<String, String> c in categoryNames.entries) {
      if (c.value == name) return c.key;
    }
    final String pk = "cat-${_next++}";
    categories.add(LedgerCategory(pk: pk, income: false));
    categoryNames[pk] = name;
    return pk;
  }

  @override
  Future<String> insertTransaction({
    required String name,
    required double amount,
    required DateTime date,
    required String categoryPk,
    required String walletPk,
  }) async {
    final String pk = "txn-${_next++}";
    transactions[pk] = LedgerTransaction(
      pk: pk,
      name: name,
      amount: amount,
      date: date,
      categoryPk: categoryPk,
      walletPk: walletPk,
      kind: RowKind.monzo,
    );
    return pk;
  }

  @override
  Future<bool> updateAmount(String pk, double amount) async {
    final LedgerTransaction? t = transactions[pk];
    if (t == null) return false;
    transactions[pk] = t.copyWith(amount: amount);
    return true;
  }

  @override
  Future<bool> moveToWallet(String pk, String walletPk) async {
    final LedgerTransaction? t = transactions[pk];
    if (t == null) return false;
    transactions[pk] = t.copyWith(walletPk: walletPk);
    return true;
  }

  @override
  Future<List<LedgerTransaction>> rowsBetween(
          DateTime start, DateTime end) async =>
      transactions.values
          .where((t) => !t.date.isBefore(start) && !t.date.isAfter(end))
          .toList();

  @override
  Future<void> relabel(String pk, String name, DateTime date) async =>
      transactions[pk] = transactions[pk]!.copyWith(name: name, date: date);

  @override
  Future<DateTime?> firstImportDate() async {
    final List<DateTime> dates = [
      for (final LedgerTransaction t in transactions.values)
        if (t.kind == RowKind.monzo) t.date
    ]..sort();
    return dates.firstOrNull;
  }

  @override
  Future<LedgerTransaction?> find(String pk) async => transactions[pk];

  @override
  Future<Set<String>> deletedInApp(Iterable<String> pks) async =>
      pks.toSet().intersection(deletedPks.keys.toSet());

  @override
  Future<bool> deletionsForgotten() async => false;

  @override
  Future<DateTime?> lastDeletionExcept(Set<String> known) async {
    final List<DateTime> times = [
      for (final e in deletedPks.entries)
        if (!known.contains(e.key)) e.value
    ]..sort();
    return times.lastOrNull;
  }

  @override
  Future<Map<String, String>> currentCategories(Iterable<String> pks) async {
    return {
      for (final String pk in pks)
        if (transactions[pk] != null) pk: transactions[pk]!.categoryPk,
    };
  }
}
