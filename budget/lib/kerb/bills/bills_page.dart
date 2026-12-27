// Kerb: the bills page, and the Kerb-tab card wired to live data.

import 'package:budget/functions.dart';
import 'package:budget/kerb/bills/bills_body.dart';
import 'package:budget/kerb/bills/bills_card.dart';
import 'package:budget/kerb/savings/savings_app.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:flutter/material.dart';

class BillsPage extends StatelessWidget {
  const BillsPage({super.key});

  @override
  Widget build(BuildContext context) => PageFramework(
        title: "Bills",
        dragDownToDismiss: true,
        listWidgets: [
          ListenableBuilder(
              listenable: savings,
              builder: (context, _) => BillsBody(
                    plan: savings.bills,
                    expected: savings.forecast?.expecting ?? const [],
                    onStopped: savings.stopExpecting,
                    onNotStopped: (s) => savings.stopExpecting(s, undo: true),
                  )),
        ],
      );
}

class KerbBillsCard extends StatelessWidget {
  const KerbBillsCard({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: savings,
        builder: (context, _) => savings.loaded
            ? BillsCard(
                plan: savings.bills,
                shortfall: savings.shortfall,
                spotted: savings.forecast?.spotted ?? const [],
                missing: savings.forecast?.late.length ?? 0,
                onTap: () => pushRoute(context, const BillsPage()),
              )
            : const SizedBox.shrink(),
      );
}
