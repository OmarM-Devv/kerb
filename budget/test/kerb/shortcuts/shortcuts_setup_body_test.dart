import 'package:budget/kerb/shortcuts/apple_pay_logger.dart';
import 'package:budget/kerb/shortcuts/shortcuts_setup_body.dart';
import 'package:budget/kerb/shortcuts/shortcuts_steps.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows the steps, URL template and runs the test', (tester) async {
    int runs = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ShortcutsSetupBody(runTest: () async {
            runs++;
            return const ApplePayLogResult(ApplePayLogStatus.logged);
          }),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('choose Transaction'), findsOneWidget);
    expect(find.textContaining('Log Apple Pay payment'), findsWidgets);
    expect(find.text(applePayUrlTemplate), findsOneWidget);

    final Finder button = find.byKey(const ValueKey('testApplePay'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(runs, 1);
    expect(find.byKey(const ValueKey('testResult')), findsOneWidget);
    expect(find.textContaining('It works'), findsOneWidget);
  });
}
