// Kerb: Settings > Kerb > Monzo sync.
//
// A thin PageFramework shell around MonzoSettingsBody
// (monzo_settings_body.dart), which takes its MonzoService as a parameter so
// it can be widget-tested without Cashew's global app state.

import 'package:budget/kerb/monzo/monzo_app.dart';
import 'package:budget/kerb/monzo/monzo_settings_body.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:flutter/material.dart';

class MonzoSettingsPage extends StatelessWidget {
  const MonzoSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      title: "Monzo sync",
      dragDownToDismiss: true,
      listWidgets: [MonzoSettingsBody(service: monzoService)],
    );
  }
}
