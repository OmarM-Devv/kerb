// Kerb: home-screen card on Cashew's home page (below the greeting banner):
// safe to spend today, days until payday, spending this period, and any
// category over (or close to) its cap. Updates live from drift streams.
//
// The rendering and state live in KerbHomeSummaryView (widget-tested); this
// wrapper connects it to the database and Cashew's navigation.

import 'package:budget/functions.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/kerb/caps/caps_page.dart';
import 'package:budget/kerb/home/kerb_home_summary_view.dart';
import 'package:budget/kerb/payday/db_sources.dart';
import 'package:budget/kerb/payday/payday_settings_page.dart';
import 'package:flutter/material.dart';

class KerbHomeSummary extends StatelessWidget {
  const KerbHomeSummary({super.key, this.offerSetup = true});

  /// Ask for a payday here when there isn't one.
  final bool offerSetup;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
        listenable: savings,
        builder: (context, _) {
          // Holds the space, so what's below doesn't jump as he goes to tap it.
          if (!savings.loaded) return const SafeToSpendWaiting();
          return KerbHomeSummaryView(
            heldPence: savings.forecast?.extraHeld ?? 0,
            heldFor: savings.forecast?.period,
            txns: const DbKerbSources(),
            categories: const DbKerbSources(),
            offerSetup: offerSetup,
            onOpenPayday: () => pushRoute(context, const PaydaySettingsPage()),
            onOpenCaps: () => pushRoute(context, const CapsPage()),
          );
        });
  }
}
