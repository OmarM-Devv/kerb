// Kerb: the small slice of Cashew's data that the payday budget, caps and
// home card need, behind interfaces so the maths and widgets are tested with
// in-memory fakes. The database-backed implementation is in db_sources.dart.
//
// Pure Dart (dart:async only).

import 'dart:async';

import 'package:budget/kerb/payday/dates.dart';

/// One transaction, reduced to what the budget maths needs.
class KerbTxn {
  const KerbTxn({
    required this.id,
    required this.amount,
    required this.date,
    required this.categoryPk,
    this.isTransfer = false,
    this.incomeCategory,
    this.name = "",
    this.isCash = false,
  });

  final String id;

  /// Signed amount in pounds; spending is negative, income/refunds positive.
  final double amount;
  final DateTime date;

  /// Main category pk (Cashew stores subcategories separately).
  final String categoryPk;

  /// Transfers between accounts, balance corrections and loans: never
  /// spending or income.
  final bool isTransfer;

  /// Whether its category is an income category (pay), as opposed to, say,
  /// money from family in Transfers. Null when unknown.
  final bool? incomeCategory;

  /// Payee, as shown in the app.
  final String name;

  /// Paid from the cash account, so it never touches the bank balance.
  final bool isCash;

  int get pence => (amount * 100).round();
}

class CategoryInfo {
  const CategoryInfo({
    required this.pk,
    required this.name,
    this.colourHex,
    this.order = 0,
  });

  final String pk;
  final String name;

  /// Cashew's colour string ("0xff4caf50"), or null.
  final String? colourHex;
  final int order;

  int? get colourValue {
    final String? hex = colourHex;
    if (hex == null) return null;
    final String digits = hex.toLowerCase().startsWith("0x")
        ? hex.substring(2)
        : hex.replaceFirst("#", "");
    final int? v = int.tryParse(digits, radix: 16);
    if (v == null) return null;
    return digits.length <= 6 ? 0xff000000 | v : v;
  }
}

abstract class KerbTxnSource {
  /// Paid transactions dated inside [range]; re-emits when transactions change.
  Stream<List<KerbTxn>> watchRange(DateRange range);
  Future<List<KerbTxn>> getRange(DateRange range);

  /// Fires (without data) whenever any transaction is added, edited or deleted.
  Stream<void> changes();
}

abstract class KerbCategorySource {
  /// Main expense categories (not income, not Cashew's balance correction).
  Stream<List<CategoryInfo>> watchExpenseCategories();
  Future<List<CategoryInfo>> getExpenseCategories();
}

/// In-memory fake of both sources, for tests.
class InMemoryKerbData implements KerbTxnSource, KerbCategorySource {
  InMemoryKerbData({List<KerbTxn>? txns, List<CategoryInfo>? categories})
      : txns = txns ?? [],
        categories = categories ?? [];

  final List<KerbTxn> txns;
  final List<CategoryInfo> categories;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  void add(KerbTxn t) {
    txns.add(t);
    _changes.add(null);
  }

  void remove(String id) {
    txns.removeWhere((t) => t.id == id);
    _changes.add(null);
  }

  void notifyChanged() => _changes.add(null);

  List<KerbTxn> _inRange(DateRange range) =>
      txns.where((t) => range.contains(t.date)).toList();

  @override
  Future<List<KerbTxn>> getRange(DateRange range) async => _inRange(range);

  @override
  Stream<List<KerbTxn>> watchRange(DateRange range) async* {
    yield _inRange(range);
    await for (final _ in _changes.stream) {
      yield _inRange(range);
    }
  }

  @override
  Stream<void> changes() => _changes.stream;

  @override
  Future<List<CategoryInfo>> getExpenseCategories() async =>
      List.of(categories);

  @override
  Stream<List<CategoryInfo>> watchExpenseCategories() async* {
    yield List.of(categories);
    await for (final _ in _changes.stream) {
      yield List.of(categories);
    }
  }
}
