// Kerb: Monzo's own spending categories, so a payment has the same category
// name in both apps. The one list: names, storage keys and icons come from
// here and nowhere else.
//
// The first eleven keep the keys (categoryPk) of Cashew's defaults, because
// caps, budgets, learned merchants and payments point at them. The rest have
// fixed keys of their own and are added to the app when a payment first needs
// one.
//
// Pure Dart.

class MonzoCategory {
  const MonzoCategory(this.code, this.name, this.pk, this.icon, this.colour,
      {this.oldName, this.income = false, this.spending = true});

  /// `transaction.category` in Monzo's API.
  final String code;

  /// What Monzo calls it on screen.
  final String name;

  /// Kerb's categoryPk. Never change one.
  final String pk;

  /// File in assets/categories, and Cashew's colour string.
  final String icon, colour;

  /// What Cashew called it, if that was different.
  final String? oldName;
  final bool income;

  /// False for money that isn't spent on anything: never sort it as a need or
  /// a want.
  final bool spending;
}

/// Kerb's categoryPk for each of Monzo's categories.
class MonzoCategoryPk {
  static const String eatingOut = "1";
  static const String groceries = "2";
  static const String shopping = "3";
  static const String transport = "4";
  static const String entertainment = "5";
  static const String bills = "6";
  static const String gifts = "7";
  static const String personalCare = "8";
  static const String expenses = "9";
  static const String holidays = "10";
  static const String income = "11";
  static const String general = "monzo-general";
  static const String family = "monzo-family";
  static const String finances = "monzo-finances";
  static const String charity = "monzo-charity";
  static const String cash = "monzo-cash";

  /// Installs from before this list have a Transfers category with a key of
  /// its own, so look it up by name.
  static const String transfers = "monzo-transfers";

  /// Reserved. Money saved is never imported as spending.
  static const String savings = "monzo-savings";
}

const List<MonzoCategory> monzoCategories = [
  MonzoCategory("eating_out", "Eating out", MonzoCategoryPk.eatingOut,
      "cutlery.png", "0xff607d8b", oldName: "Dining"),
  MonzoCategory("groceries", "Groceries", MonzoCategoryPk.groceries,
      "groceries.png", "0xff4caf50"),
  MonzoCategory("shopping", "Shopping", MonzoCategoryPk.shopping,
      "shopping.png", "0xffe91e63"),
  MonzoCategory("transport", "Transport", MonzoCategoryPk.transport,
      "tram.png", "0xffffeb3b", oldName: "Transit"),
  MonzoCategory("entertainment", "Entertainment",
      MonzoCategoryPk.entertainment, "popcorn.png", "0xff2196f3"),
  MonzoCategory("bills", "Bills", MonzoCategoryPk.bills,
      "bills.png", "0xff4caf50", oldName: "Bills & Fees"),
  MonzoCategory("gifts", "Gifts", MonzoCategoryPk.gifts,
      "gift.png", "0xfff44336"),
  MonzoCategory("personal_care", "Personal care",
      MonzoCategoryPk.personalCare, "flower.png", "0xff9c27b0",
      oldName: "Beauty"),
  MonzoCategory("expenses", "Expenses", MonzoCategoryPk.expenses,
      "briefcase.png", "0xff795548", oldName: "Work"),
  MonzoCategory("holidays", "Holidays", MonzoCategoryPk.holidays,
      "plane.png", "0xffff9800", oldName: "Travel"),
  MonzoCategory("income", "Income", MonzoCategoryPk.income,
      "coin.png", "0xff9575cd", income: true, spending: false),
  MonzoCategory("general", "General", MonzoCategoryPk.general,
      "box.png", "0xff9e9e9e"),
  MonzoCategory("family", "Family", MonzoCategoryPk.family,
      "parents.png", "0xff009688"),
  MonzoCategory("finances", "Finances", MonzoCategoryPk.finances,
      "bank.png", "0xff3f51b5"),
  MonzoCategory("charity", "Charity", MonzoCategoryPk.charity,
      "heart.png", "0xffff5722"),
  MonzoCategory("cash", "Cash", MonzoCategoryPk.cash,
      "money.png", "0xff8bc34a"),
  MonzoCategory("transfers", "Transfers", MonzoCategoryPk.transfers,
      "exchange-arrows.png", "0xff00bcd4", spending: false),
  MonzoCategory("savings", "Savings", MonzoCategoryPk.savings,
      "piggy-bank.png", "0xff03a9f4", spending: false),
];

final Map<String, MonzoCategory> _byCode = {
  for (final MonzoCategory c in monzoCategories) c.code: c
};
final Map<String, MonzoCategory> _byPk = {
  for (final MonzoCategory c in monzoCategories) c.pk: c
};

/// The category Monzo's [code] stands for. A code Kerb doesn't know (one he
/// made himself in Monzo, "category_0000...") is General, as Monzo doesn't
/// say what it's called.
MonzoCategory monzoCategoryFor(String code) =>
    _byCode[code] ?? _byCode["general"]!;

/// The Monzo category kept under Kerb's [pk], or null for one of his own.
MonzoCategory? monzoCategoryByPk(String pk) => _byPk[pk];
