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
  const KerbHomeSummary({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
        listenable: savings,
        builder: (context, _) {
          if (!savings.loaded) return const SizedBox.shrink();
          return KerbHomeSummaryView(
            heldPence: savings.forecast?.extraHeld ?? 0,
            txns: const DbKerbSources(),
            categories: const DbKerbSources(),
            onOpenPayday: () => pushRoute(context, const PaydaySettingsPage()),
            onOpenCaps: () => pushRoute(context, const CapsPage()),
          );
        });
  }
}
