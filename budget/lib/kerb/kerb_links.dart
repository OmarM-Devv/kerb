// Kerb: handles kerb:// URLs before Cashew's own app-link handling.
//
//   kerb://monzo-auth?code=...&state=...   Monzo OAuth redirect (Monzo feature)
//   kerb://applepay?merchant=..&amount=..&card=..  Shortcuts auto-log (budgeting feature)
//   kerb://home, food, review, add?amount=750&category=3   iPhone widgets
//
// Returns true when Kerb handled the link, so Cashew's handler is skipped.
// Called before Cashew's throttle and onboarding checks so the OAuth
// redirect is never dropped.
//
// Any app or web page can open these, so the widget links only ever open a
// screen. kerb://add fills in a purchase; he still has to save it.

import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/kerb/food/food_card.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/review/review_page.dart';
import 'package:budget/kerb/widgets/cash_app.dart';
import 'package:budget/main.dart' show pageNavigationFrameworkKey;
import 'package:budget/pages/addTransactionPage.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:flutter/material.dart';
import 'package:budget/kerb/shortcuts/apple_pay_app.dart';

Future<bool> kerbHandleAppLink(BuildContext? context, Uri uri) async {
  if (uri.scheme != "kerb") return false;
  final String route = uri.host.isNotEmpty
      ? uri.host
      : (uri.pathSegments.isNotEmpty ? uri.pathSegments.first : "");

  // --- Monzo OAuth redirect (Monzo feature) ---
  if (route == "monzo-auth") {
    // Runs the token exchange; approval polling and the full-history
    // import continue in the background (see monzo_app.dart / monzo_service.dart).
    await monzoHandleAuthRedirect(uri);
    return true;
  }

  // --- end Monzo ---

  // --- Apple Pay / Shortcuts (budgeting feature) ---
  if (route == "applepay") {
    // Ignored until onboarding is done; never falls through to Cashew.
    await kerbHandleApplePayLink(uri);
    return true;
  }
  // --- end Apple Pay ---

  // --- iPhone widgets ---
  if (const {"home", "food", "review", "add"}.contains(route)) {
    if (_repeated(uri)) return true;
    // Opened by the link, the app has no screens yet.
    if (!await _screensReady()) return true;
    try {
      await _open(route, uri);
    } catch (e) {
      debugPrint("Kerb: link '$route' failed: ${e.runtimeType}");
    }
    return true;
  }
  // --- end widgets ---

  debugPrint("Kerb: unhandled link route '$route'");
  return false;
}

(Uri, DateTime)? _last;

/// When a link opens the app, app_links gives it twice: once as the first link
/// and again on the stream.
bool _repeated(Uri uri) {
  final (Uri, DateTime)? last = _last;
  final DateTime now = DateTime.now();
  _last = (uri, now);
  return last != null &&
      last.$1 == uri &&
      now.difference(last.$2).abs() < const Duration(seconds: 1);
}

@visibleForTesting
bool Function() kerbScreensReady =
    () => pageNavigationFrameworkKey.currentState?.mounted == true;

/// False if he hasn't finished setting up, or leaves Kerb locked.
Future<bool> _screensReady() async {
  for (int i = 0; i < 600; i++) {
    if (appStateSettings["hasOnboarded"] != true) return false;
    if (kerbScreensReady()) return true;
    await Future.delayed(const Duration(milliseconds: 100));
  }
  return false;
}

Future<void> _open(String route, Uri uri) async {
  switch (route) {
    case "home":
      if (await closeOpenPages(navigatorKey.currentState)) {
        pageNavigationFrameworkKey.currentState?.changePage(0);
      }
    case "food":
      _push(route, const FoodPage());
    case "review":
      _push(route, const ReviewPage());
    case "add":
      final (:int? pence, :String? category) = addLinkValues(uri);
      final TransactionCategory? picked = category == null
          ? null
          : await database.getCategoryInstanceOrNull(category);
      final bool usable =
          picked != null && picked.categoryPk != "0" && !picked.income;
      final TransactionCategory? main =
          usable && picked.mainCategoryPk != null
              ? await database.getCategoryInstanceOrNull(picked.mainCategoryPk!)
              : null;
      // The database is about to be replaced: anything added now would go.
      if (await kerbRestorePending(KerbStore.instance)) return;
      final String cash = await ensureCashAccount(KerbStore.instance);
      await pushRoute(
        navigatorKey.currentContext,
        AddTransactionPage(
          routesToPopAfterDelete: RoutesToPopAfterDelete.None,
          // With a category, straight to the amount.
          askAmountOnly: usable,
          selectedAmount: pence == null ? null : -pence / 100,
          selectedCategory: usable ? main ?? picked : null,
          selectedSubCategory: main == null ? null : picked,
          selectedWallet: await database.getWalletInstanceOrNull(cash),
          // Nothing left to ask when the link has both.
          startInitialAddTransactionSequence: pence == null || !usable,
        ),
      );
      // Off the withdrawal it came from, as the widget's own buttons do.
      await settleCash();
  }
}

/// The values in kerb://add, each null unless it makes sense.
({int? pence, String? category}) addLinkValues(Uri uri) {
  Map<String, String> q;
  try {
    q = uri.queryParameters;
  } catch (_) {
    return (pence: null, category: null); // broken %-encoding
  }
  final String amount = q["amount"] ?? "", category = q["category"] ?? "";
  final int pence =
      RegExp(r"^\d{1,7}$").hasMatch(amount) ? int.parse(amount) : 0;
  return (
    pence: pence > 0 && pence <= maxQuickPence ? pence : null,
    category: category.isEmpty || category.length > 100 ? null : category,
  );
}

/// Goes back to the first screen, one page at a time so a half-typed payment
/// asks before it's thrown away. False if one stayed open.
Future<bool> closeOpenPages(NavigatorState? navigator) async {
  if (navigator == null) return false;
  while (true) {
    final Route<dynamic> top = _top(navigator);
    if (top.isFirst) return true;
    await navigator.maybePop();
    // Cashew's pages decide a moment later.
    await Future.delayed(const Duration(milliseconds: 100));
    if (top.isActive) return false;
  }
}

Route<dynamic> _top(NavigatorState navigator) {
  late Route<dynamic> top;
  navigator.popUntil((route) {
    top = route;
    return true;
  });
  return top;
}

void _push(String name, Widget page) {
  final NavigatorState? navigator = navigatorKey.currentState;
  if (navigator == null || _top(navigator).settings.name == "kerb:$name") return;
  navigator.push(MaterialPageRoute<void>(
      settings: RouteSettings(name: "kerb:$name"), builder: (_) => page));
}
