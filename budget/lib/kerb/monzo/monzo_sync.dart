// Kerb: Monzo -> app transaction sync (reads Monzo, writes only to the local
// app database through MonzoLedger).
//
// First run after approval: pulls the FULL history (Monzo only allows more
// than 90 days during the first 5 minutes after access is approved in the
// Monzo app). Afterwards: incremental from the newest synced transaction
// minus a 3-day overlap (to catch pending -> settled amount changes),
// clamped to the last 89 days.
//
// Import rules:
//   * declined transactions are skipped;
//   * pot transfers and moves between his own accounts are skipped, so
//     moving money into a pot is not counted as spending;
//   * everything else (card payments, direct debits, faster payments,
//     income) is imported into the "Monzo" wallet, pence -> pounds, sign kept;
//   * a Monzo transaction matching an Apple Pay log already in the app is
//     linked to it instead of inserted (nothing counts twice);
//   * Monzo `transfers` (rent, money to family, payments to people) go to a
//     "Transfers" category Kerb creates, not Shopping, unless Omar has
//     taught it a category for that payee;
//   * money to or from his own accounts at other banks (his own name as
//     payee, or a payee on his list) is imported into Cashew's
//     balance-correction category, so it is never counted as spending;
//   * Monzo id -> transactionPk and the category Kerb assigned are kept in
//     KerbStore; if Omar re-categorises an imported transaction, the next
//     sync teaches the categoriser that merchant's new category.

import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_dedupe.dart';
import 'package:budget/kerb/monzo/monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/monzo/own_accounts.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/secret_store.dart';

class MonzoSyncResult {
  int inserted = 0;
  int linked = 0;
  int updated = 0;
  int skipped = 0;
  int learned = 0;
  int fetched = 0;

  /// Earlier imports moved from Shopping to Transfers.
  int recategorised = 0;

  /// Earlier imports re-filed as moves between his own accounts.
  int ownMoved = 0;
  bool fullHistory = false;

  /// Full history was wanted but only ~90 days were available.
  bool partial = false;

  @override
  String toString() =>
      "MonzoSyncResult(fetched: $fetched, inserted: $inserted, linked: $linked, "
      "updated: $updated, skipped: $skipped, learned: $learned, "
      "fullHistory: $fullHistory, partial: $partial)";
}

class MonzoSync {
  MonzoSync({
    required this.api,
    required this.ledger,
    KerbStore? store,
    MerchantCategoriser? categoriser,
    DateTime Function()? now,
  })  : _store = store,
        _categoriser = categoriser,
        _now = now ?? DateTime.now;

  static const Duration overlap = Duration(days: 3);
  static const Duration incrementalLimit = Duration(days: 89);
  static const Duration fullHistoryWindow = Duration(minutes: 5);
  static const int pendingRecheckLimit = 30;

  final MonzoApiClient api;
  final MonzoLedger ledger;
  final KerbStore? _store;
  final MerchantCategoriser? _categoriser;
  final DateTime Function() _now;

  KerbStore get store => _store ?? KerbStore.instance;
  MerchantCategoriser get categoriser =>
      _categoriser ?? MerchantCategoriser(store);

  /// Open current accounts (`uk_retail`), for the account picker.
  Future<List<MonzoAccount>> currentAccounts() async =>
      (await api.listAccounts())
          .where((a) => a.isCurrentAccount && !a.closed)
          .toList();

  /// Remembers [account] as the one to sync.
  Future<void> chooseAccount(MonzoAccount account) async {
    await api.secrets.write(MonzoSecretKeys.accountId, account.id);
    final MonzoSyncState state = await MonzoSyncState.load(store);
    state.accountLabel = account.label;
    state.accountCreated = account.created;
    await state.save(store);
  }

  /// Picks the account to sync: the saved one if still open, else the first
  /// open uk_retail current account. Also returns all own account ids
  /// (for spotting transfers between his own accounts).
  Future<(String, Set<String>, List<String>)> _resolveAccount(
      MonzoSyncState state) async {
    final List<MonzoAccount> accounts = await api.listAccounts();
    final Set<String> own = {for (final a in accounts) a.id};
    final String? saved = await api.secrets.read(MonzoSecretKeys.accountId);
    final List<MonzoAccount> open = accounts.where((a) => !a.closed).toList();
    MonzoAccount? chosen;
    for (final MonzoAccount a in open) {
      if (a.id == saved) chosen = a;
    }
    chosen ??= open.where((a) => a.isCurrentAccount).firstOrNull;
    if (chosen == null) {
      throw const MonzoApiException(404, "no_open_current_account");
    }
    if (chosen.id != saved) {
      await api.secrets.write(MonzoSecretKeys.accountId, chosen.id);
    }
    state.accountLabel = chosen.label;
    state.accountCreated = chosen.created;
    return (chosen.id, own, chosen.ownerNames);
  }

  /// Runs one sync. [forceFull] re-pulls as much history as Monzo allows.
  Future<MonzoSyncResult> run({bool forceFull = false}) async {
    final MonzoSyncResult result = MonzoSyncResult();
    final MonzoSyncState state = await MonzoSyncState.load(store);
    final DateTime now = _now().toUtc();

    final (String accountId, Set<String> ownAccounts, List<String> owners) =
        await _resolveAccount(state);
    final OwnAccounts ownExternal = OwnAccounts(
        payees: await OwnAccounts.loadPayees(store), ownerNames: owners);
    final String? ownUserId = await api.userId();
    state.walletPk = await ledger.ensureMonzoWallet(knownWalletPk: state.walletPk);
    await state.save(store);
    final List<LedgerCategory> categories = await ledger.mainCategories();

    // Learn from Omar's re-categorisations before importing anything new.
    result.learned = await learnCorrections();
    if (!state.transfersMigrated) {
      result.recategorised = await _moveOldTransfers(state);
      state.transfersMigrated = true;
      await state.save(store);
    }
    result.ownMoved = await _refileOwnAccounts(ownExternal);

    final DateTime floor = now.subtract(incrementalLimit);
    final bool wantFull = forceFull || !state.fullHistoryDone;
    DateTime? since;
    if (wantFull) {
      final DateTime? approved = state.approvedAt;
      final bool inWindow =
          approved != null && now.difference(approved) < fullHistoryWindow;
      if (inWindow) {
        since = state.accountCreated; // null = from the very start
        result.fullHistory = true;
      } else {
        since = floor;
        result.partial = true;
      }
    } else {
      final DateTime base = state.lastTransactionAt ?? floor;
      since = base.subtract(overlap);
      if (since.isBefore(floor)) since = floor;
    }

    final _Context ctx = _Context(
      accountId: accountId,
      ownAccounts: ownAccounts,
      ownUserId: ownUserId,
      walletPk: state.walletPk!,
      categories: categories,
      state: state,
      result: result,
      ownExternal: ownExternal,
    );

    Future<void> fetchFrom(DateTime? from) async {
      result.fetched += await api.forEachTransactionPage(
        accountId,
        since: from,
        onPage: (page) => _processPage(page, ctx),
      );
    }

    try {
      await fetchFrom(since);
    } on MonzoInsufficientPermissions {
      // Older than 90 days refused (the 5-minute window has closed):
      // fall back to what Monzo still allows.
      if (!result.fullHistory) rethrow;
      result.fullHistory = false;
      result.partial = true;
      await fetchFrom(floor);
    }

    // Pending transactions older than the overlap can still settle at a
    // different amount (hotels, fuel): re-read a few individually.
    await _recheckPending(ctx, since ?? floor, floor);

    if (wantFull) {
      state.fullHistoryDone = true;
      state.fullHistoryPartial = result.partial;
    }
    state.lastSyncAt = now;
    state.lastError = null;
    await state.save(store);
    return result;
  }

  /// Local CSV and API imports share identity, category learning and Apple Pay
  /// reconciliation. A statement must never advance the online sync cursor.
  Future<MonzoSyncResult> importStatement(List<MonzoTransaction> rows) async {
    final state = await MonzoSyncState.load(store);
    state.walletPk = await ledger.ensureMonzoWallet(knownWalletPk:state.walletPk);
    final result = MonzoSyncResult()..fetched=rows.length;
    result.learned = await learnCorrections();
    final ownExternal =
        OwnAccounts(payees: await OwnAccounts.loadPayees(store));
    result.ownMoved = await _refileOwnAccounts(ownExternal);
    final ctx = _Context(accountId:'',ownAccounts:{},ownUserId:null,
      walletPk:state.walletPk!,categories:await ledger.mainCategories(),
      state:state,result:result,statement:true,ownExternal:ownExternal);
    for(int i=0;i<rows.length;i+=100){
      await _processPage(rows.skip(i).take(100).toList(),ctx);
    }
    return result;
  }

  Future<void> _recheckPending(
      _Context ctx, DateTime windowStart, DateTime floor) async {
    final MonzoImportMap map = await MonzoImportMap.load(store);
    final List<String> ids = map.records.entries
        .where((e) =>
            !e.value.settled &&
            !e.value.deleted &&
            e.value.created.isBefore(windowStart) &&
            e.value.created.isAfter(floor))
        .map((e) => e.key)
        .take(pendingRecheckLimit)
        .toList();
    for (final String id in ids) {
      final MonzoTransaction t = await api.getTransaction(id);
      await _processPage([t], ctx);
    }
  }

  Future<void> _processPage(List<MonzoTransaction> page, _Context ctx) {
    return withMonzoImportsLock(() async {
      final MonzoImportMap map = await MonzoImportMap.load(store);
      final Set<String> linkedPks = map.linkedPks;

      // One DB query per page for Apple Pay candidates.
      final List<MonzoTransaction> fresh = page
          .where((t) => !map.records.containsKey(t.id))
          .toList();
      List<LedgerTransaction> applePay = const [];
      if (fresh.isNotEmpty) {
        DateTime lo = fresh.first.created, hi = fresh.first.created;
        for (final MonzoTransaction t in fresh) {
          if (t.created.isBefore(lo)) lo = t.created;
          if (t.created.isAfter(hi)) hi = t.created;
        }
        applePay = await ledger.applePayTransactionsBetween(
          lo.subtract(defaultDedupeWindow),
          hi.add(defaultDedupeWindow),
        );
      }

      for (final MonzoTransaction t in page) {
        await _processOne(t, ctx, map, linkedPks, applePay);
      }
      await map.save(store);
      await ctx.state.save(store);
    });
  }

  Future<void> _processOne(
    MonzoTransaction t,
    _Context ctx,
    MonzoImportMap map,
    Set<String> linkedPks,
    List<LedgerTransaction> applePay,
  ) async {
    final MonzoSyncResult r = ctx.result;
    if (t.isDeclined || isInternalMove(t, ctx.ownAccounts, ctx.ownUserId)) {
      r.skipped++;
      return;
    }
    final DateTime? last = ctx.state.lastTransactionAt;
    if (!ctx.statement && (last == null || t.created.isAfter(last))) {
      ctx.state.lastTransactionAt = t.created;
    }

    final MonzoImportRecord? known = map.records[t.id];
    if (known != null) {
      if (known.deleted) return;
      known.sourceCategory ??= t.category;
      if (ctx.statement) {
        r.skipped++;
        return;
      }
      known.sourceCategory = t.category ?? known.sourceCategory;
      known.created = t.created;
      known.merchant = t.title;
      if (known.pence != t.amountPence) {
        final bool ok = await ledger.updateAmount(known.pk, t.amount);
        if (ok) {
          known.pence = t.amountPence;
          r.updated++;
        } else {
          known.deleted = true;
        }
      }
      known.settled = t.isSettled;
      return;
    }

    if (t.amountPence == 0) {
      r.skipped++;
      return;
    }

    // Already logged by Apple Pay? Link instead of inserting.
    final DedupeEntry incoming = DedupeEntry(
      id: t.id,
      amount: t.amount,
      time: t.created,
      merchant: t.title,
      source: "monzo",
    );
    final Map<String, LedgerTransaction> byPk = {
      for (final LedgerTransaction a in applePay)
        if (!linkedPks.contains(a.pk)) a.pk: a,
    };
    final DedupeEntry? dup = findDuplicate(
      incoming,
      byPk.values.map((a) => DedupeEntry(
            id: a.pk,
            amount: a.amount,
            time: a.date,
            merchant: a.name,
            source: "applePay",
          )),
    );
    if (dup != null) {
      final LedgerTransaction existing = byPk[dup.id]!;
      await ledger.moveToWallet(existing.pk, ctx.walletPk);
      map.records[t.id] = MonzoImportRecord(
        pk: existing.pk,
        categoryPk: existing.categoryPk,
        pence: t.amountPence,
        created: t.created,
        merchant: t.title,
        sourceCategory: t.category,
        settled: t.isSettled,
        linkedApplePay: true,
      );
      linkedPks.add(existing.pk);
      r.linked++;
      return;
    }

    final String categoryPk =
        ctx.ownExternal.matches(t.title, isTransfer: isTransferLike(t))
            ? await ledger.ensureOwnTransferCategory()
            : await _categoryFor(t, ctx);
    final String pk = await ledger.insertTransaction(
      name: t.title,
      amount: t.amount,
      date: t.created.toLocal(),
      categoryPk: categoryPk,
      walletPk: ctx.walletPk,
    );
    map.records[t.id] = MonzoImportRecord(
      pk: pk,
      categoryPk: categoryPk,
      pence: t.amountPence,
      created: t.created,
      merchant: t.title,
      sourceCategory: t.category,
      settled: t.isSettled,
    );
    linkedPks.add(pk);
    ctx.state.importedCount++;
    r.inserted++;
  }

  /// A bank transfer rather than a card payment.
  static bool isTransferLike(MonzoTransaction t) =>
      t.category == "transfers" ||
      (t.merchant == null && (t.counterpartyName?.trim().isNotEmpty ?? false));

  /// Re-files earlier imports that match his own accounts (for example after
  /// he adds a payee to the list). Runs every sync; cheap, local only.
  Future<int> _refileOwnAccounts(OwnAccounts own) {
    if (own.payees.isEmpty && own.ownerNames.isEmpty) return Future.value(0);
    return withMonzoImportsLock(() async {
      final MonzoImportMap map = await MonzoImportMap.load(store);
      String? pk;
      int moved = 0;
      for (final MonzoImportRecord r in map.records.values) {
        if (r.deleted || r.linkedApplePay) continue;
        if (!own.matches(r.merchant,
            isTransfer: r.sourceCategory == "transfers")) continue;
        pk ??= await ledger.ensureOwnTransferCategory();
        if (r.categoryPk == pk) continue;
        if (await ledger.setCategory(r.pk, pk)) {
          r.categoryPk = pk;
          moved++;
        } else {
          r.deleted = true;
        }
      }
      if (moved > 0) await map.save(store);
      return moved;
    });
  }

  /// Pot transfers, round-ups and moves between his own accounts.
  static bool isInternalMove(
      MonzoTransaction t, Set<String> ownAccounts, String? ownUserId) {
    if (t.metadata.containsKey("pot_id") ||
        t.metadata.containsKey("pot_account_id")) {
      return true;
    }
    if (t.scheme == "uk_retail_pot") return true;
    if (t.description.startsWith("pot_")) return true;
    if (t.category == "savings") return true;
    final String? cpAccount = t.counterpartyAccountId;
    if (cpAccount != null && ownAccounts.contains(cpAccount)) return true;
    final String? cpUser = t.counterpartyUserId;
    if (cpUser != null && ownUserId != null && cpUser == ownUserId) return true;
    return false;
  }

  static const String transfersName = "Transfers";
  static const String transfersIcon = "exchange-arrows.png";

  Future<String> _transfersCategory(MonzoSyncState state,
      [List<LedgerCategory>? categories]) async {
    final String pk = await ledger.ensureExpenseCategory(
        transfersName, transfersIcon,
        knownPk: state.transfersCategoryPk);
    state.transfersCategoryPk = pk;
    if (categories != null && !categories.any((c) => c.pk == pk)) {
      categories.add(LedgerCategory(pk: pk, income: false));
    }
    return pk;
  }

  /// Transfers imported before the Transfers category existed landed in
  /// Shopping (or the first expense category). Move the ones Omar hasn't
  /// re-categorised himself.
  Future<int> _moveOldTransfers(MonzoSyncState state) {
    return withMonzoImportsLock(() async {
      final MonzoImportMap map = await MonzoImportMap.load(store);
      String? pk;
      int moved = 0;
      for (final MonzoImportRecord r in map.records.values) {
        if (r.deleted || r.sourceCategory != "transfers") continue;
        if (await categoriser.learnedCategoryPk(r.merchant) != null) continue;
        pk ??= await _transfersCategory(state);
        if (r.categoryPk == pk) continue;
        if (await ledger.setCategory(r.pk, pk)) {
          r.categoryPk = pk;
          moved++;
        } else {
          r.deleted = true;
        }
      }
      await map.save(store);
      return moved;
    });
  }

  Future<String> _categoryFor(MonzoTransaction t, _Context ctx) async {
    final List<LedgerCategory> categories = ctx.categories;
    if (t.category == "transfers" &&
        await categoriser.learnedCategoryPk(t.title) == null) {
      return _transfersCategory(ctx.state, categories);
    }
    final Set<String> pks = {for (final c in categories) c.pk};
    final Set<String> incomePks = {
      for (final c in categories)
        if (c.income) c.pk
    };
    final String? suggested = await categoriser.suggest(
      merchant: t.title,
      monzoCategory: t.category,
      existingCategoryPks: pks,
    );
    final String? firstIncome =
        categories.where((c) => c.income).map((c) => c.pk).firstOrNull;
    final String? firstExpense =
        categories.where((c) => !c.income).map((c) => c.pk).firstOrNull;

    if (t.amountPence > 0) {
      // Income goes to an income category; a refund from a shop stays in
      // that shop's (expense) category, offsetting the spend.
      if (suggested != null &&
          (incomePks.contains(suggested) || t.category != "income")) {
        return suggested;
      }
      return firstIncome ?? suggested ?? firstExpense ?? "0";
    }
    if (suggested != null && !incomePks.contains(suggested)) return suggested;
    if (pks.contains(CashewDefaultCategory.shopping) &&
        !incomePks.contains(CashewDefaultCategory.shopping)) {
      return CashewDefaultCategory.shopping;
    }
    return firstExpense ?? firstIncome ?? "0";
  }

  /// For every mapped transaction whose category in the app differs from the
  /// one Kerb assigned, teach the categoriser the new category for that
  /// merchant. Returns how many corrections were learned.
  Future<int> learnCorrections() {
    return withMonzoImportsLock(() async {
      final MonzoImportMap map = await MonzoImportMap.load(store);
      final Map<String, MonzoImportRecord> active = {
        for (final e in map.records.entries)
          if (!e.value.deleted) e.key: e.value,
      };
      if (active.isEmpty) return 0;
      final Map<String, String> current = await ledger
          .currentCategories(active.values.map((r) => r.pk).toSet());
      int learned = 0;
      for (final MonzoImportRecord r in active.values) {
        final String? now = current[r.pk];
        if (now == null) {
          r.deleted = true;
        } else if (now != r.categoryPk) {
          await categoriser.learn(r.merchant, now);
          r.categoryPk = now;
          learned++;
        }
      }
      await map.save(store);
      return learned;
    });
  }
}

class _Context {
  _Context({
    required this.accountId,
    required this.ownAccounts,
    required this.ownUserId,
    required this.walletPk,
    required this.categories,
    required this.state,
    required this.result,
    this.statement=false,
    this.ownExternal = const OwnAccounts(),
  });

  final String accountId;
  final Set<String> ownAccounts;
  final String? ownUserId;
  final String walletPk;
  final List<LedgerCategory> categories;
  final MonzoSyncState state;
  final bool statement;
  final OwnAccounts ownExternal;
  final MonzoSyncResult result;
}
