// App lock: hides the figures in the app switcher, asks again after a minute
// away, and never throws away what he was doing.

import 'package:budget/struct/initializeBiometrics.dart';
import 'package:budget/struct/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shell_harness.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  int asked = 0;
  bool passes = true;

  setUp(() {
    asked = 0;
    passes = true;
    mockChannel('plugins.flutter.io/local_auth', (c) {
      switch (c.method) {
        case 'authenticate':
          asked++;
          return passes;
        case 'getAvailableBiometrics' || 'getEnrolledBiometrics':
          return <String>['face'];
        default:
          return true;
      }
    });
  });

  Future<void> pump(WidgetTester tester, {required bool lock}) async {
    phoneSize(tester);
    appStateSettings = {
      "requireAuth": lock,
      "appAnimations": 0,
      "font": "Avenir",
      "materialYou": false,
      "outlinedIcons": false,
      "increaseTextContrast": false,
      "batterySaver": true,
    };
    await tester.pumpWidget(MaterialApp(
        builder: (_, child) => InitializeBiometrics(child: child!),
        home: const Scaffold(body: _Counter())));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> goTo(WidgetTester tester, List<AppLifecycleState> states) async {
    for (final AppLifecycleState s in states) {
      binding.handleAppLifecycleStateChanged(s);
    }
    // iOS stops drawing once hidden, so ask for the frame it would have drawn.
    binding.scheduleForcedFrame();
    await tester.pump();
  }

  const List<AppLifecycleState> back = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed
  ];
  const List<AppLifecycleState> away = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused
  ];

  Finder lock() => find.byKey(const ValueKey("lock"));

  testWidgets('off: never asks, never covers', (tester) async {
    await pump(tester, lock: false);
    expect(find.text('0'), findsOneWidget);
    await goTo(tester, [AppLifecycleState.inactive]);
    expect(lock(), findsNothing);
    await goTo(tester, [AppLifecycleState.resumed]);
    expect(asked, 0);
  });

  testWidgets('nothing is built until he is in', (tester) async {
    passes = false;
    await pump(tester, lock: true);
    expect(asked, 1);
    expect(find.byType(_Counter, skipOffstage: false), findsNothing);
    // Not locked out: a tap asks again.
    passes = true;
    await tester.tap(lock());
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('0'), findsOneWidget);
    expect(lock(), findsNothing);
  });

  testWidgets('covered in the app switcher, and a quick look away is free',
      (tester) async {
    await pump(tester, lock: true);
    await tester.tap(find.text('0'));
    await tester.pump();
    await goTo(tester, [AppLifecycleState.inactive]);
    expect(lock(), findsOneWidget);
    await goTo(tester, [AppLifecycleState.resumed]);
    expect(lock(), findsNothing);
    await goTo(tester, away);
    await goTo(tester, back);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 1);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('a minute away asks again and keeps his place', (tester) async {
    await pump(tester, lock: true);
    await tester.tap(find.text('0'));
    await tester.pump();
    InitializeBiometrics.clock = () => DateTime(2026, 1, 1, 12);
    addTearDown(() => InitializeBiometrics.clock = DateTime.now);
    await goTo(tester, away);
    InitializeBiometrics.clock = () => DateTime(2026, 1, 1, 12, 5);
    passes = false;
    await goTo(tester, back);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 2);
    expect(lock(), findsOneWidget);
    passes = true;
    await tester.tap(lock());
    await tester.pump(const Duration(seconds: 1));
    expect(lock(), findsNothing);
    expect(find.text('1'), findsOneWidget);
  });
}

class _Counter extends StatefulWidget {
  const _Counter();
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int taps = 0;
  @override
  Widget build(BuildContext context) => TextButton(
      onPressed: () => setState(() => taps++), child: Text('$taps'));
}
