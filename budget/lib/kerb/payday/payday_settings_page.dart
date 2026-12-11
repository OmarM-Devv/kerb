// Kerb: payday budget settings (payday rule, expected income and overtime,
// money kept aside). The form itself is PaydaySettingsBody.
import 'package:budget/kerb/payday/payday_settings_body.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:flutter/material.dart';

class PaydaySettingsPage extends StatelessWidget {
  const PaydaySettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const PageFramework(
      title: "Payday budget",
      dragDownToDismiss: true,
      resizeToAvoidBottomInset: true,
      listWidgets: [PaydaySettingsBody()],
    );
  }
}
