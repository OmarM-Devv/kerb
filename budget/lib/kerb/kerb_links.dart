// Kerb: handles kerb:// URLs before Cashew's own app-link handling.
//
//   kerb://monzo-auth?code=...&state=...   Monzo OAuth redirect (Monzo feature)
//   kerb://applepay?merchant=..&amount=..&card=..  Shortcuts auto-log (budgeting feature)
//
// Returns true when Kerb handled the link, so Cashew's handler is skipped.
// Called before Cashew's throttle and onboarding checks so the OAuth
// redirect is never dropped.

import 'package:budget/kerb/monzo/monzo_app.dart';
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

  debugPrint("Kerb: unhandled link route '$route'");
  return false;
}
