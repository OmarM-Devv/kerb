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
//   * each payment goes in the category of the same name as Monzo's
//     (categorise/monzo_categories.dart), unless Omar has taught Kerb one for
//     that merchant. Payments older builds filed elsewhere are moved once,
//     and a category he changes later in Monzo follows, but never for a
//     payment he moved in Kerb;
//   * money to or from his own accounts at other banks (his own name as
//     payee, or a payee on his list) is imported into Cashew's
//     balance-correction category, so it is never counted as spending;
//   * Monzo id -> transactionPk and the category Kerb assigned are kept in
//     KerbStore; if Omar re-categorises an imported transaction, the next
//     sync teaches the categoriser that merchant's new category;
//   * a payment already in the app but missing from that map (a restored
//     backup, a tap, one he typed in) is recognised, not added again
//     (payment_match.dart);
//   * a mapped payment missing from the app counts as deleted only if the
//     app recorded the deletion; otherwise the database is an older backup:
//     the payment is imported again and every other row in range is compared
//     with Monzo;
//   * a pending payment that Monzo later declines, or that he says was
//     cancelled, is set to £0;
//   * where Kerb can't be sure, it counts the payment once, deletes nothing,
//     and lists it for review (sync_review.dart).

import 'package:budget/kerb/caps/caps_store.dart';
import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/categorise/monzo_categories.dart';
import 'package:budget/kerb/dedupe/dedupe.dart';
import 'package:budget/kerb/food/food.dart' show brandMatch;
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_api.dart';
import 'package:budget/kerb/monzo/monzo_dedupe.dart';
import 'package:budget/kerb/monzo/monzo_ledger.dart';
import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/monzo/own_accounts.dart';
import 'package:budget/kerb/monzo/monzo_state.dart';
import 'package:budget/kerb/monzo/payment_match.dart';
import 'package:budget/kerb/monzo/secret_store.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:budget/kerb/savings/saved_moves.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/shortcuts/apple_pay_card.dart';
import 'package:budget/kerb/shortcuts/tap_log.dart';

class MonzoSyncResult {
  int inserted = 0;
  int linked = 0;
  int updated = 0;
  int skipped = 0;
  int learned = 0;
  int fetched = 0;

  /// Already in the app but not in the import map (restored backup).
  int recognised = 0;

  /// Earlier payments moved to the category Monzo has them in.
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

  /// How often this month and last are read again for changed categories.
  static const Duration recheckCategories = Duration(hours: 6);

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
    final String? saved = await api.secrets.read(MonzoSecretKeys.accountId);
    await api.secrets.write(MonzoSecretKeys.accountId, account.id);
    final MonzoSyncState state = await MonzoSyncState.load(store);
    if (saved != null && saved != account.id) _startOver(state);
    state.accountLabel = account.label;
    state.accountCreated = account.created;
    await state.save(store);
  }

  /// Another account: how far the last one was read means nothing for it.
  static void _startOver(MonzoSyncState state) => state
    ..fullHistoryDone = false
    ..lastTransactionAt = null;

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
      if (saved != null) _startOver(state);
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

    await _reconcileWithLedger(state);
    // Learn from Omar's re-categorisations before importing anything new.
    result.learned = await learnCorrections();
    result.recategorised = await _fileOldImports(state, categories);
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
      // Not synced for longer than Monzo lets Kerb look back (an old backup,
      // or Kerb unused for months): there's a gap, so say so.
      if ((state.lastSyncAt ?? base).isBefore(floor)) {
        result.partial = true;
        state.fullHistoryPartial = true;
      }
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
      recovering: wantFull || state.lastTransactionAt == null,
      cards: await MonzoCards.load(store),
      now: now,
      deletedUntil: await _unexplainedDeletion(state),
    );

    Future<void> fetchFrom(DateTime? from) async {
      ctx.since = from;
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
    await _noteSavedMoves(ctx, since);
    await _recheckCategories(ctx, wantFull ? null : since, floor);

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
    await _reconcileWithLedger(state);
    result.learned = await learnCorrections();
    final categories = await ledger.mainCategories();
    result.recategorised = await _fileOldImports(state, categories);
    final ownExternal =
        OwnAccounts(payees: await OwnAccounts.loadPayees(store));
    result.ownMoved = await _refileOwnAccounts(ownExternal);
    final ctx = _Context(accountId:'',ownAccounts:{},ownUserId:null,
      walletPk:state.walletPk!,categories:categories,
      state:state,result:result,statement:true,ownExternal:ownExternal,
      recovering:true,cards:await MonzoCards.load(store),now:_now().toUtc(),
      deletedUntil:await _unexplainedDeletion(state));
    for(int i=0;i<rows.length;i+=100){
      await _processPage(rows.skip(i).take(100).toList(),ctx);
    }
    return result;
  }

  /// Remembers what he moved to pots or his own other accounts, which safe to
  /// spend needs to know: planned savings are held back until they've moved.
  Future<void> _noteSavedMoves(_Context ctx, DateTime? since) async {
    final SavedMoves moves = await SavedMoves.load(store);
    void note(MonzoTransaction t) {
      if (t.isDeclined) {
        moves.remove(t.id);
      } else if (isPotMove(t)) {
        moves.add(t.id, -t.amountPence, t.created);
      }
    }

    ctx.potMoves.forEach(note);
    // The first time, also read the ones from before Kerb noted them.
    final DateTime from = ctx.now.subtract(SavedMoves.kept);
    if (!moves.complete) {
      try {
        if (since != null && since.isAfter(from)) {
          await api.forEachTransactionPage(ctx.accountId,
              since: from, onPage: (page) async => page.forEach(note));
        }
        moves.complete = true;
      } on Exception {
        // Try again next time; until then planned savings stay held back.
      }
    }
    String? own;
    for (final MapEntry<String, MonzoImportRecord> e
        in (await MonzoImportMap.load(store)).records.entries) {
      final MonzoImportRecord r = e.value;
      moves.remove(e.key);
      if (r.created.isBefore(from) ||
          r.deleted ||
          r.sourceCategory != "savings" &&
              !ctx.ownExternal.matches(r.merchant,
                  isTransfer: r.sourceCategory == "transfers")) continue;
      own ??= await ledger.ensureOwnTransferCategory();
      if (r.categoryPk == own) moves.add(e.key, -r.pence, r.created);
    }
    await moves.save(store, ctx.now);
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
      final MonzoTransaction t;
      try {
        t = await api.getTransaction(id);
      } on MonzoAuthExpired {
        rethrow;
      } on MonzoApiException catch (e) {
        // One payment Monzo won't return must not stop the whole sync.
        if (e.statusCode == 404) await _pendingGone(id);
        continue;
      }
      await _processPage([t], ctx);
    }
  }

  /// Monzo no longer knows a pending payment. It may have been cancelled, so
  /// ask rather than guess, and stop looking it up.
  Future<void> _pendingGone(String id) => withMonzoImportsLock(() async {
        final MonzoImportMap map = await MonzoImportMap.load(store);
        final MonzoImportRecord? r = map.records[id];
        if (r == null) return;
        await SyncReview.add(
            store,
            SyncReview(
                id: id,
                kind: ReviewKind.gone,
                matchedTo: r.pk,
                monzoPence: 0,
                appPence: r.pence,
                text: "${_describe(r.merchant, r.pence, r.created)} was "
                    "pending and Monzo no longer lists it. Was it cancelled?"));
        r.settled = true;
        await map.save(store);
      });

  /// Brings the import map in line with the database it describes. Cashew
  /// records every deletion, so a payment that's missing without a record was
  /// never in this database (an older backup was restored): forget it, look
  /// back as far as Monzo allows so it's imported again, and check the rows
  /// that are there, which may be out of date too.
  Future<void> _reconcileWithLedger(MonzoSyncState state) =>
      withMonzoImportsLock(() async {
        final MonzoImportMap map = await MonzoImportMap.load(store);
        final Map<String, String> present =
            await ledger.currentCategories(map.linkedPks);
        final Set<String> missing =
            map.linkedPks.difference(present.keys.toSet());
        final Set<String> deleted = missing.isEmpty
            ? const {}
            : await ledger.deletedInApp(missing);
        final bool forgetful =
            missing.isNotEmpty && await ledger.deletionsForgotten();
        final DateTime now = _now().toUtc();
        final DateTime floor = now.subtract(incrementalLimit);
        final List<String> lost = [];
        for (final MapEntry<String, MonzoImportRecord> e
            in map.records.entries) {
          final MonzoImportRecord r = e.value;
          if (present.containsKey(r.pk)) {
            r.deleted = r.deletionKnown = false;
          } else if (deleted.contains(r.pk) || r.deletionKnown) {
            r.deleted = r.deletionKnown = true;
          } else if (r.deleted && forgetful) {
            // An older build says deleted, and the proof may be long gone.
            await _askToAdd(e.key, r.merchant, r.pence, r.created);
            r.deletionKnown = true;
          } else {
            lost.add(e.key);
          }
        }
        final bool unlinked = lost.isNotEmpty ||
            await kerbRestoredWithoutState(store) ||
            (map.records.isEmpty &&
                state.unlinkedUntil == null &&
                await ledger.firstImportDate() != null);
        if (unlinked) {
          state
            ..unlinkedFrom = (await ledger.firstImportDate())?.toUtc()
            ..unlinkedUntil = now
            ..lastTransactionAt = null;
          for (final String id in lost) {
            await SyncReview.remove(store, id);
            // Too old for a normal sync: only a full re-import has it.
            if (map.records.remove(id)!.created.isBefore(floor)) {
              state.fullHistoryPartial = true;
            }
          }
          for (final MonzoImportRecord r in map.records.values) {
            if (r.deleted) continue;
            r.verify = true;
            // Not a correction he made: the row is just older.
            r
              ..categoryPk = present[r.pk]!
              ..filed = false
              ..chosen = false
              ..movingTo = null;
          }
          await state.save(store);
        }
        if (unlinked || map.records.isNotEmpty) await map.save(store);
        await kerbForgetRestoredWithoutState(store);
      });

  /// After an unlinked restore, the last deletion in the database that Kerb
  /// can't put a payment to. Payments missing from before then may have been
  /// deleted on purpose.
  Future<DateTime?> _unexplainedDeletion(MonzoSyncState state) async =>
      state.unlinkedUntil == null
          ? null
          : ledger.lastDeletionExcept(
              (await MonzoImportMap.load(store)).linkedPks);

  Future<void> _askToAdd(
          String id, String name, int pence, DateTime created) =>
      SyncReview.add(
          store,
          SyncReview(
              id: id,
              kind: ReviewKind.add,
              text: "${_describe(name, pence, created)} is in Monzo but not in "
                  "Kerb. You may have deleted it, so Kerb hasn't added it."));

  /// Drops questions about an amount once he has changed the row to it, or
  /// deleted the row.
  Future<void> dropAnswered() async {
    for (final SyncReview q in await SyncReview.load(store)) {
      if (q.kind != ReviewKind.amount && q.kind != ReviewKind.gone) continue;
      final LedgerTransaction? row = await ledger.find(q.matchedTo ?? "");
      if (row == null || row.pence == q.monzoPence) {
        await SyncReview.remove(store, q.id);
      }
    }
  }

  static String _describe(String name, int pence, DateTime date) {
    final DateTime d = date.toLocal();
    final String where = name.trim().isEmpty ? "" : " at ${name.trim()}";
    return "${formatGbp(pence.abs() / 100)}$where on "
        "${d.day.toString().padLeft(2, "0")}/"
        "${d.month.toString().padLeft(2, "0")}/${d.year}";
  }

  /// The first answer in the review list ([SyncReview.yes]).
  Future<void> confirmMatch(SyncReview item) async {
    await withMonzoImportsLock(() async {
      final MonzoImportMap map = await MonzoImportMap.load(store);
      final MonzoImportRecord? r = map.records[item.id];
      if (r == null) return;
      switch (item.kind) {
        case ReviewKind.note:
          return;
        case ReviewKind.add:
          if (r.deleted) await _giveOwnRow(item.id, r, map);
        case ReviewKind.amount:
          await _answerAmount(item, r, item.monzoPence);
        case ReviewKind.gone:
          await _answerAmount(item, r, item.monzoPence);
          r.pence = 0;
          await map.save(store);
        case ReviewKind.match:
          if (r.pk != item.matchedTo) return;
          final LedgerTransaction? row = await ledger.find(r.pk);
          if (row != null && r.linkedApplePay) {
            final String? wallet = (await MonzoSyncState.load(store)).walletPk;
            if (wallet != null) await ledger.moveToWallet(row.pk, wallet);
            await MonzoCards.confirm(store, row.card);
          }
          r.unsure = false;
          await map.save(store);
      }
    });
    await SyncReview.remove(store, item.id);
    // Same payment, but the amounts still differ: that's the next question.
    if (item.kind == ReviewKind.match) {
      final MonzoImportRecord? r =
          (await MonzoImportMap.load(store)).records[item.id];
      final LedgerTransaction? row = r == null ? null : await ledger.find(r.pk);
      if (row != null && row.pence != r!.pence) {
        await _flagAmount(item.id, row, r.pence);
      }
    }
  }

  /// The second answer in the review list ([SyncReview.no]).
  Future<void> splitMatch(SyncReview item) async {
    await withMonzoImportsLock(() async {
      final MonzoImportMap map = await MonzoImportMap.load(store);
      final MonzoImportRecord? r = map.records[item.id];
      if (r == null) return;
      if (item.kind == ReviewKind.amount) {
        await _answerAmount(item, r, item.appPence);
      } else if (item.kind == ReviewKind.match && r.pk == item.matchedTo) {
        if (!await _rematch(item.id, r, map)) {
          await _giveOwnRow(item.id, r, map);
        }
      }
    });
    await SyncReview.remove(store, item.id);
  }

  Future<void> _answerAmount(
      SyncReview item, MonzoImportRecord r, int? pence) async {
    if (pence == null || r.pk != item.matchedTo) return;
    final LedgerTransaction? row = await ledger.find(r.pk);
    if (row != null && row.pence != pence) {
      await ledger.updateAmount(r.pk, pence / 100);
    }
  }

  /// The row [r] was matched to isn't its own. If another payment fits that
  /// row and was added separately, the two swap, so nothing is added twice.
  Future<bool> _rematch(
      String id, MonzoImportRecord r, MonzoImportMap map) async {
    final LedgerTransaction? row = await ledger.find(r.pk);
    if (row == null) return false;
    final PaymentMatcher matcher = PaymentMatcher(
        taps: await TapLog.load(store),
        cards: await MonzoCards.load(store),
        loose: (_) => false);
    MapEntry<String, MonzoImportRecord>? best;
    PaymentMatch? bestMatch;
    for (final MapEntry<String, MonzoImportRecord> e in map.records.entries) {
      final MonzoImportRecord o = e.value;
      if (e.key == id ||
          o.deleted ||
          o.unsure ||
          o.linkedApplePay ||
          o.typedIn ||
          o.pence == 0) continue;
      final PaymentMatch? m = matcher.pair([
        MonzoTransaction(
            id: e.key, created: o.created, amountPence: o.pence,
            currency: "GBP", description: o.merchant)
      ], [
        row
      ])[e.key];
      if (m == null || m.fit.rank == 7 || m.fit.rank == 8) continue;
      if (bestMatch == null ||
          m.fit.rank < bestMatch.fit.rank ||
          m.fit.rank == bestMatch.fit.rank && m.gap < bestMatch.gap) {
        best = e;
        bestMatch = m;
      }
    }
    if (best == null) return false;
    final MonzoImportRecord o = best.value;
    final LedgerTransaction? other = await ledger.find(o.pk);
    if (other == null) return false;
    final bool untouched = other.name.trim() == o.merchant.trim() &&
        sameMinute(other.date, o.created);
    // Ask first: if Kerb closes here, the question is only repeated.
    if (bestMatch!.fit.unsure) {
      await _flagMatch(best.key, o.merchant, o.pence, o.created, row);
    }
    o
      ..pk = row.pk
      ..linkedApplePay = r.linkedApplePay
      ..typedIn = r.typedIn
      ..keepCategory = r.keepCategory
      ..categoryPk = row.categoryPk
      ..unsure = bestMatch.fit.unsure;
    r
      ..pk = other.pk
      ..linkedApplePay = false
      ..typedIn = false
      ..keepCategory = false
      ..categoryPk = other.categoryPk
      ..unsure = false;
    await map.save(store);
    // Kerb's own import, not changed since: it now stands for [r].
    if (untouched) {
      await ledger.relabel(other.pk, r.merchant, r.created.toLocal());
      if (other.pence != r.pence) {
        await ledger.updateAmount(other.pk, r.pence / 100);
      }
    }
    if (!o.unsure && o.linkedApplePay) {
      final String? wallet = (await MonzoSyncState.load(store)).walletPk;
      if (wallet != null) await ledger.moveToWallet(row.pk, wallet);
    }
    return true;
  }

  /// Gives a payment a row of its own. If Kerb was closed halfway through
  /// last time, uses the row that was added then.
  Future<void> _giveOwnRow(
      String id, MonzoImportRecord r, MonzoImportMap map) async {
    final MonzoSyncState state = await MonzoSyncState.load(store);
    final Set<String> taken = map.linkedPks;
    LedgerTransaction? row;
    for (final LedgerTransaction x in await ledger.rowsBetween(
        r.created.subtract(sameTapWindow), r.created.add(sameTapWindow))) {
      if (x.kind == RowKind.monzo &&
          !taken.contains(x.pk) &&
          x.pence == r.pence &&
          x.name.trim() == r.merchant.trim() &&
          sameMinute(x.date, r.created)) row = x;
    }
    r
      ..categoryPk = row?.categoryPk ??
          await _categoryFor(r.merchant, r.sourceCategory, r.pence, state,
              await ledger.mainCategories())
      ..filed = true
      ..chosen = false
      ..pk = row?.pk ??
          await ledger.insertTransaction(
            name: r.merchant,
            amount: r.pence / 100,
            date: r.created.toLocal(),
            categoryPk: r.categoryPk,
            walletPk: await ledger.ensureMonzoWallet(
                knownWalletPk: state.walletPk),
          )
      ..linkedApplePay = false
      ..typedIn = false
      ..unsure = false
      ..deleted = false
      ..deletionKnown = false;
    await map.save(store);
  }

  Future<void> _processPage(List<MonzoTransaction> page, _Context ctx) {
    return withMonzoImportsLock(() async {
      final MonzoImportMap map = await MonzoImportMap.load(store);
      final Set<String> linkedPks = map.linkedPks;

      // One DB query per page for rows these payments may already be.
      final List<MonzoTransaction> fresh = page
          .where((t) =>
              !map.records.containsKey(t.id) &&
              !isInternalMove(t, ctx.ownAccounts, ctx.ownUserId))
          .toList();
      Map<String, PaymentMatch> matches = const {};
      ctx.taps = await TapLog.load(store);
      if (fresh.isNotEmpty) {
        DateTime lo = fresh.first.created, hi = fresh.first.created;
        for (final MonzoTransaction t in fresh) {
          if (t.created.isBefore(lo)) lo = t.created;
          if (t.created.isAfter(hi)) hi = t.created;
        }
        matches = PaymentMatcher(
          taps: ctx.taps,
          cards: ctx.cards,
          loose: (t) => ctx.recovering || ctx.unlinked(t),
          since: ctx.since,
          until: hi,
        ).pair(fresh, [
          for (final LedgerTransaction r in await ledger.rowsBetween(
              lo.subtract(defaultDedupeWindow), hi.add(defaultDedupeWindow)))
            if (!linkedPks.contains(r.pk)) r
        ]);
      }

      for (final MonzoTransaction t in page) {
        await _processOne(t, ctx, map, linkedPks, matches[t.id]);
      }
      await map.save(store);
      await ctx.state.save(store);
      ctx.result.recategorised += await _finishMoves(map);
    });
  }

  /// Sets a mapped payment's amount to [pence], unless he changed the amount
  /// himself: then his stays and the difference is flagged.
  Future<void> _syncAmount(
      MonzoTransaction t, MonzoImportRecord known, int pence, _Context ctx) async {
    final LedgerTransaction? row = await ledger.find(known.pk);
    if (row == null) return; // deleted just now; the next sync records it
    if (known.verify) {
      await _compareAmount(t, row, pence, ctx, known);
    } else if (row.pence != known.pence || known.typedIn || known.unsure) {
      if (row.pence != pence) await _flagAmount(t.id, row, pence);
    } else if (await ledger.updateAmount(known.pk, pence / 100)) {
      ctx.result.updated++;
    }
    known.pence = pence;
  }

  /// For a row from an older database, where the amount may be out of date or
  /// his own. One saved after the payment settled is his. Otherwise Monzo's
  /// is used, and he's told either way.
  Future<void> _compareAmount(MonzoTransaction t, LedgerTransaction row,
      int pence, _Context ctx, MonzoImportRecord known) async {
    if (row.pence == pence) return;
    final DateTime? saved = row.modified?.toUtc();
    final bool his = known.typedIn ||
        known.unsure ||
        (saved != null &&
            t.settled != null &&
            saved.isAfter(t.settled!) &&
            // A time in the future means the clock can't be trusted.
            !saved.isAfter(ctx.now));
    // Declined at the amount it was imported with: nothing of his to lose.
    final bool plain = isVoid(t) && row.pence == t.amountPence;
    if (!plain) await _flagAmount(t.id, row, pence, changed: !his);
    if (!his && await ledger.updateAmount(row.pk, pence / 100)) {
      ctx.result.updated++;
    }
  }

  Future<void> _flagAmount(String id, LedgerTransaction row, int pence,
          {bool changed = false}) =>
      SyncReview.add(
          store,
          SyncReview(
              id: id,
              kind: ReviewKind.amount,
              matchedTo: row.pk,
              monzoPence: pence,
              appPence: row.pence,
              text: "${_describe(row.name, row.pence, row.date)}: Monzo says "
                  "${formatGbp(pence.abs() / 100)}. "
                  "${changed ? "Kerb now uses Monzo's amount." : "Kerb kept the amount in the app."}"));

  /// Ties a payment to the row it already is.
  Future<void> _adopt(
      MonzoTransaction t, PaymentMatch m, _Context ctx, MonzoImportMap map) async {
    final MonzoSyncResult r = ctx.result;
    final LedgerTransaction row = m.row;
    final bool tap = row.kind == RowKind.applePay;
    final int pence = isVoid(t) ? 0 : t.amountPence;
    final MonzoImportRecord record = MonzoImportRecord(
      pk: row.pk,
      categoryPk: row.categoryPk,
      pence: pence,
      created: t.created,
      merchant: t.title,
      sourceCategory: t.category,
      settled: isVoid(t) || t.isSettled,
      linkedApplePay: tap,
      typedIn: row.kind == RowKind.manual,
      unsure: m.fit.unsure,
      // Not where Kerb would file it: he moved it, so leave it there.
      keepCategory:
          ctx.ownExternal.matches(t.title, isTransfer: isTransferLike(t)) &&
              row.categoryPk != await ledger.ensureOwnTransferCategory(),
    );
    if (m.fit.unsure) {
      await _flagMatch(t.id, t.title, t.amountPence, t.created, row);
    } else if (row.pence != pence) {
      final int? logged = ctx.taps[row.pk]?.pence;
      if (logged != null && logged != row.pence) {
        await _flagAmount(t.id, row, pence); // he changed the tap
      } else if (logged != null || isVoid(t) && row.pence == t.amountPence) {
        if (tap) await _flagAmount(t.id, row, pence, changed: true);
        await ledger.updateAmount(row.pk, pence / 100);
      } else if (ctx.unlinked(t)) {
        await _compareAmount(t, row, pence, ctx, record);
      } else {
        await _flagAmount(t.id, row, pence);
      }
    }
    if (tap && !m.fit.unsure) await ledger.moveToWallet(row.pk, ctx.walletPk);
    await _aim(record, ctx.state, ctx.categories);
    map.records[t.id] = record;
    if (tap) {
      r.linked++;
    } else {
      ctx.state.importedCount++;
      r.recognised++;
    }
  }

  Future<void> _processOne(
    MonzoTransaction t,
    _Context ctx,
    MonzoImportMap map,
    Set<String> linkedPks,
    PaymentMatch? match,
  ) async {
    final MonzoSyncResult r = ctx.result;
    final MonzoImportRecord? known = map.records[t.id];
    if (known != null && !known.deleted && !ctx.statement) {
      final int pence = isVoid(t) ? 0 : t.amountPence;
      // Declined since it was imported: £0 rather than deleted, so nothing
      // vanishes.
      if (known.verify || t.isDeclined && known.pence != 0) {
        await _syncAmount(t, known, pence, ctx);
        known.verify = false;
      }
      if (t.isDeclined) {
        known.settled = true;
        return;
      }
    }
    if (known == null && match != null) {
      await _adopt(t, match, ctx, map);
      linkedPks.add(match.row.pk);
      if (!ctx.statement &&
          (ctx.state.lastTransactionAt?.isBefore(t.created) ?? true)) {
        ctx.state.lastTransactionAt = t.created;
      }
      return;
    }
    // One already in the app is kept up to date even if he has since filed it
    // under Savings in Monzo.
    if (t.isDeclined ||
        (known == null || known.deleted) &&
            isInternalMove(t, ctx.ownAccounts, ctx.ownUserId)) {
      if (isPotMove(t)) ctx.potMoves.add(t);
      r.skipped++;
      return;
    }
    final DateTime? last = ctx.state.lastTransactionAt;
    if (!ctx.statement && (last == null || t.created.isAfter(last))) {
      ctx.state.lastTransactionAt = t.created;
    }

    if (known != null) {
      if (known.deleted) return;
      final bool changed = !ctx.statement &&
          t.category != null &&
          known.sourceCategory != null &&
          t.category != known.sourceCategory;
      final bool saved = known.sourceCategory == "savings";
      known.sourceCategory =
          changed ? t.category : known.sourceCategory ?? t.category;
      await _aim(known, ctx.state, ctx.categories,
          changed: changed, saved: saved);
      if (ctx.statement) {
        r.skipped++;
        return;
      }
      known.created = t.created;
      known.merchant = t.title;
      if (known.pence != t.amountPence) {
        await _syncAmount(t, known, t.amountPence, ctx);
      }
      known.settled = t.isSettled;
      return;
    }

    if (t.amountPence == 0) {
      r.skipped++;
      return;
    }

    if (ctx.maybeDeleted(t)) {
      await _askToAdd(t.id, t.title, t.amountPence, t.created);
      map.records[t.id] = MonzoImportRecord(
        pk: "",
        categoryPk: await _categoryFor(
            t.title, t.category, t.amountPence, ctx.state, ctx.categories),
        pence: t.amountPence,
        created: t.created,
        merchant: t.title,
        sourceCategory: t.category,
        settled: t.isSettled,
        filed: true,
        deleted: true,
        deletionKnown: true,
      );
      r.skipped++;
      return;
    }

    final String categoryPk =
        ctx.ownExternal.matches(t.title, isTransfer: isTransferLike(t))
            ? await ledger.ensureOwnTransferCategory()
            : await _categoryFor(
            t.title, t.category, t.amountPence, ctx.state, ctx.categories);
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
      filed: true,
    );
    linkedPks.add(pk);
    ctx.state.importedCount++;
    r.inserted++;
  }

  Future<void> _flagMatch(String id, String name, int pence, DateTime created,
          LedgerTransaction row) =>
      SyncReview.add(
          store,
          SyncReview(
              id: id,
              kind: ReviewKind.match,
              matchedTo: row.pk,
              text: "Monzo payment ${_describe(name, pence, created)} looks "
                  "like ${_describe(row.name, row.pence, row.date)} already in "
                  "Kerb, so it was counted once."));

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
      for (final MonzoImportRecord r in map.records.values) {
        if (r.deleted ||
            r.linkedApplePay ||
            r.keepCategory ||
            r.typedIn ||
            r.unsure) continue;
        if (!own.matches(r.merchant,
            isTransfer: r.sourceCategory == "transfers")) continue;
        pk ??= await ledger.ensureOwnTransferCategory();
        if (r.categoryPk != pk) r.movingTo = pk;
      }
      return _finishMoves(map);
    });
  }

  /// Into or out of a pot, round-ups included.
  static bool isPotMove(MonzoTransaction t) =>
      t.metadata.containsKey("pot_id") ||
      t.metadata.containsKey("pot_account_id") ||
      t.scheme == "uk_retail_pot" ||
      t.description.startsWith("pot_") ||
      t.category == "savings";

  /// Pot transfers, round-ups and moves between his own accounts.
  static bool isInternalMove(
      MonzoTransaction t, Set<String> ownAccounts, String? ownUserId) {
    if (isPotMove(t)) return true;
    final String? cpAccount = t.counterpartyAccountId;
    if (cpAccount != null && ownAccounts.contains(cpAccount)) return true;
    final String? cpUser = t.counterpartyUserId;
    if (cpUser != null && ownUserId != null && cpUser == ownUserId) return true;
    return false;
  }

  /// The category in the app for Monzo's [code]. One he renamed is still used,
  /// one he made with the same name too, and one he deleted never comes back.
  Future<String> _filedUnder(String code, MonzoSyncState state,
      List<LedgerCategory> categories) async {
    final MonzoCategory c = monzoCategoryFor(code);
    bool has(String? pk) => categories.any((x) => x.pk == pk);
    if (c.code == "transfers" && has(state.transfersCategoryPk)) {
      return state.transfersCategoryPk!;
    }
    final List<String> named = [
      for (final LedgerCategory x in categories)
        if (x.income == c.income &&
            x.name.trim().toLowerCase() == c.name.toLowerCase()) x.pk
    ];
    // Kerb's own first: limits and the eating out total go by its key.
    String pk = has(c.pk) ? c.pk : named.firstOrNull ?? c.pk;
    if (!has(pk)) {
      if (await ledger.categoryDeleted(pk)) {
        if (c.code != "general") {
          return _filedUnder("general", state, categories);
        }
        return has(MonzoCategoryPk.shopping)
            ? MonzoCategoryPk.shopping
            : categories
                    .where((x) => !x.income && x.pk != _balancing)
                    .firstOrNull
                    ?.pk ??
                _balancing;
      }
      await ledger.createCategory(c);
      categories.add(LedgerCategory(pk: pk, income: c.income, name: c.name));
    }
    if (c.code == "transfers") state.transfersCategoryPk = pk;
    return pk;
  }

  /// Cashew's balance-correction category, which nothing counts as spending.
  static const String _balancing = "0";

  /// What he taught Kerb for this merchant, if it can be used.
  Future<String?> _taught(String merchant, String? code, int pence,
      List<LedgerCategory> categories) async {
    final String? pk = await categoriser.learnedCategoryPk(merchant);
    final LedgerCategory? c =
        categories.where((x) => x.pk == pk).firstOrNull;
    if (c == null) return null;
    // Money out never counts as income, nor pay as anything else.
    return (pence < 0 ? c.income : code == "income" && !c.income) ? null : pk;
  }

  Future<String> _categoryFor(String merchant, String? code, int pence,
          MonzoSyncState state, List<LedgerCategory> categories) async =>
      await _taught(merchant, code, pence, categories) ??
      (code == "savings"
          ? await ledger.ensureOwnTransferCategory()
          : await _filedUnder(
              code == null && pence > 0
                  ? "income"
                  : code == null || code == "income" && pence < 0
                      ? "general"
                      : code,
              state,
              categories));

  /// Builds before Monzo's own names: what they'd have filed [r] under.
  /// [guess] is what Kerb filed a tap under, when it was noted.
  static bool _asOldKerbFiled(MonzoImportRecord r, String? guess) {
    const Map<String, String> old = {
      "eating_out": "1", "groceries": "2", "shopping": "3", "transport": "4",
      "entertainment": "5", "bills": "6", "finances": "6", "gifts": "7",
      "charity": "7", "personal_care": "8", "expenses": "9", "holidays": "10",
      "cash": "3", "general": "3", "family": "3", "income": "11",
    };
    final String? pk = old[r.sourceCategory];
    final bool shop = r.categoryPk == MonzoCategoryPk.shopping;
    if (r.linkedApplePay) {
      // A tap starts as a guess, from before Monzo's category is known.
      if (guess != null) return r.categoryPk == guess;
      return shop ||
          r.categoryPk == MonzoCategoryPk.general ||
          r.categoryPk == MonzoCategoryPk.eatingOut &&
              brandMatch(MerchantCategoriser.keyFor(r.merchant));
    }
    if (r.pence > 0) return r.categoryPk == (pk ?? MonzoCategoryPk.income);
    return r.categoryPk == pk && pk != MonzoCategoryPk.income ||
        shop && (pk == null || pk == MonzoCategoryPk.income);
  }

  /// Decides where [r] belongs now: once for payments filed by an older build
  /// or logged as a tap, and again when Monzo's category has [changed]. Only
  /// sets [MonzoImportRecord.movingTo]; [_finishMoves] does the rest.
  Future<void> _aim(MonzoImportRecord r, MonzoSyncState state,
      List<LedgerCategory> categories, {bool changed = false, bool saved = false}) async {
    if (r.deleted ||
        r.typedIn ||
        r.unsure ||
        r.keepCategory ||
        r.chosen ||
        r.sourceCategory == null ||
        r.filed && !changed) return;
    final bool kerbs = r.filed ||
        _asOldKerbFiled(
            r,
            r.linkedApplePay
                ? (await TapLog.guesses(store))[r.pk]
                : null);
    r.filed = true;
    if (!kerbs) {
      final String pk = monzoCategoryFor(r.sourceCategory!).pk;
      r.chosen = r.categoryPk != pk &&
          !(pk == MonzoCategoryPk.transfers &&
              r.categoryPk == state.transfersCategoryPk);
      return;
    }
    // His own account elsewhere, unless Kerb put it there as savings.
    if (r.categoryPk == _balancing && !saved) return;
    if (await _taught(r.merchant, r.sourceCategory, r.pence, categories) !=
        null) return;
    final String pk = await _categoryFor(
        r.merchant, r.sourceCategory, r.pence, state, categories);
    if (pk != r.categoryPk) r.movingTo = pk;
  }

  /// Moves every row on its way to another category. Safe to repeat.
  Future<int> _finishMoves(MonzoImportMap map) async {
    final List<MonzoImportRecord> moving = [
      for (final MonzoImportRecord r in map.records.values)
        if (r.movingTo != null) r
    ];
    if (moving.isEmpty) return 0;
    await map.save(store);
    final Set<String> done = await ledger.refile({
      for (final MonzoImportRecord r in moving)
        r.pk: (from: r.categoryPk, to: r.movingTo!)
    });
    for (final MonzoImportRecord r in moving) {
      if (done.contains(r.pk)) {
        r.categoryPk = r.movingTo!;
      } else {
        r.chosen = true; // changed just now, or in a subcategory of his
      }
      r.movingTo = null;
    }
    await map.save(store);
    return done.length;
  }

  /// Payments an older build filed, where Kerb kept Monzo's category.
  Future<int> _fileOldImports(
          MonzoSyncState state, List<LedgerCategory> categories) =>
      withMonzoImportsLock(() async {
        final MonzoImportMap map = await MonzoImportMap.load(store);
        final List<MonzoImportRecord> old = [
          for (final MonzoImportRecord r in map.records.values)
            if (!r.filed && !r.deleted) r
        ];
        for (final MonzoImportRecord r in old) {
          await _aim(r, state, categories);
        }
        if (!old.any((r) => r.filed)) return 0;
        await state.save(store);
        await _explainLimits(old, categories);
        final int moved = await _finishMoves(map);
        await map.save(store);
        return moved;
      });

  /// A limit on Shopping also counted General, Family and Cash until now. It
  /// counts less from here on, so say so rather than let it go quietly.
  Future<void> _explainLimits(List<MonzoImportRecord> old,
      List<LedgerCategory> categories) async {
    final Set<String> limited = {
      ...await ledger.budgetedCategories(),
      for (final cap in await CapsStore(store).loadCaps()) cap.categoryPk,
    };
    String name(String pk) =>
        categories.where((c) => c.pk == pk).firstOrNull?.name ??
        monzoCategoryByPk(pk)?.name ??
        "";
    for (final String pk in limited) {
      final List<String> out = {
        for (final MonzoImportRecord r in old)
          if (r.categoryPk == pk && r.movingTo != null) name(r.movingTo!)
      }.where((n) => n.isNotEmpty).toList()
        ..sort();
      if (out.isEmpty) continue;
      await SyncReview.add(
          store,
          SyncReview(
              id: "limit-$pk",
              text: "Your ${name(pk)} limit used to count "
                  "${out.join(", ")} too. ${out.length == 1 ? "That's" : "They're"} "
                  "now separate, as in Monzo, so check the limit still suits "
                  "you."));
    }
  }

  static const String categoriesKey = "categories.monzo";

  /// Once per database, as Kerb opens: gives categories that still have
  /// Cashew's names Monzo's, and moves past payments to match. Needs no
  /// connection. An older backup brings back a store without
  /// [categoriesKey], so it runs again on what was restored.
  Future<void> useMonzoCategories() async {
    if (await store.getString(categoriesKey) != null) return;
    final List<LedgerCategory> all = await ledger.mainCategories();
    for (final MonzoCategory c in monzoCategories) {
      final String? old = c.oldName;
      // He already has one by that name: two would be worse.
      if (old == null || all.any((x) => x.name.trim() == c.name)) continue;
      await ledger.renameCategory(c.pk, old, c.name);
    }
    // Not when the import map is another database's: sync sorts that out first.
    if (!await kerbRestoredWithoutState(store)) {
      await learnCorrections();
      await _fileOldImports(
          await MonzoSyncState.load(store), await ledger.mainCategories());
    }
    await store.setString(categoriesKey, "1");
  }

  /// Every few hours, reads this month and last again (all Monzo allows, the
  /// first time), for categories he changed in the Monzo app. Comes after
  /// everything else, so new payments don't wait for it.
  Future<void> _recheckCategories(
      _Context ctx, DateTime? since, DateTime floor) async {
    final DateTime? last = ctx.state.categoriesReadAt;
    if (since != null) {
      if (last != null && ctx.now.difference(last) < recheckCategories) return;
      final DateTime day = ctx.now.toLocal();
      DateTime from = last == null
          ? floor
          : DateTime(day.year, day.month - 1).toUtc();
      if (from.isBefore(floor)) from = floor;
      if (from.isBefore(since)) {
        ctx.since = from;
        try {
          await api.forEachTransactionPage(ctx.accountId,
              since: from,
              until: since,
              onPage: (page) => _processPage(page, ctx));
        } on MonzoUnreachable {
          return; // try again next time
        } on MonzoAuthExpired {
          rethrow;
        } on MonzoApiException {
          return;
        }
      }
    }
    ctx.state.categoriesReadAt = ctx.now;
  }

  /// For every mapped transaction whose category in the app differs from the
  /// one Kerb assigned, teach the categoriser the new category for that
  /// merchant. Returns how many corrections were learned.
  Future<int> learnCorrections() {
    return withMonzoImportsLock(() async {
      final MonzoImportMap map = await MonzoImportMap.load(store);
      await _finishMoves(map); // cut short last time: Kerb's, not his
      final Map<String, MonzoImportRecord> active = {
        for (final e in map.records.entries)
          if (!e.value.deleted) e.key: e.value,
      };
      if (active.isEmpty) return 0;
      final Map<String, String> current = await ledger
          .currentCategories(active.values.map((r) => r.pk).toSet());
      int learned = 0;
      String? own;
      for (final MonzoImportRecord r in active.values) {
        final String? now = current[r.pk];
        // Missing: _reconcileWithLedger decides whether it was deleted.
        if (now == null) continue;
        if (now != r.categoryPk) {
          await categoriser.learn(r.merchant, now);
          own ??= await ledger.ensureOwnTransferCategory();
          if (r.categoryPk == own) r.keepCategory = true;
          if (now == own) r.keepCategory = false;
          r
            ..categoryPk = now
            ..chosen = true
            ..filed = true;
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
    this.recovering = false,
    this.cards = const MonzoCards(),
    required this.now,
    this.deletedUntil,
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

  /// The import map may be missing payments that are in the app.
  final bool recovering;
  final MonzoCards cards;

  final DateTime now;

  final List<MonzoTransaction> potMoves = [];

  /// See _unexplainedDeletion.
  final DateTime? deletedUntil;

  /// Apple Pay taps as they were logged, by transactionPk.
  Map<String, LoggedTap> taps = const {};

  /// From before a restore that lost the links.
  bool unlinked(MonzoTransaction t) =>
      state.unlinkedUntil != null && !t.created.isAfter(state.unlinkedUntil!);

  /// Missing from a restored database that covers its date, and something
  /// was deleted there after it was made.
  bool maybeDeleted(MonzoTransaction t) =>
      unlinked(t) &&
      deletedUntil != null &&
      !deletedUntil!.isBefore(t.created) &&
      state.unlinkedFrom != null &&
      !t.created.isBefore(state.unlinkedFrom!);

  /// Start of the range being fetched (null = from the beginning).
  DateTime? since;
}
