import 'package:animations/animations.dart';
import 'package:budget/functions.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/animatedExpanded.dart';
import 'package:budget/widgets/breathingAnimation.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

enum AuthResult {
  waiting,
  authenticated,
  unauthenticated,
  error,
  errorBackupRestoreLaunch,
}

bool authAvailable = false;

Future<AuthResult> checkBiometrics({
  bool checkAlways = false,
}) async {
  try {
    if (kIsWeb) {
      authAvailable = false;
      await updateSettings("requireAuth", false, updateGlobalState: false);
      return AuthResult.authenticated;
    }

    final LocalAuthentication auth = LocalAuthentication();
    authAvailable =
        await auth.isDeviceSupported() || await auth.canCheckBiometrics;

    final bool requireAuth =
        checkAlways || appStateSettings["requireAuth"] == true;
    if (requireAuth == false) return AuthResult.authenticated;

    await auth.stopAuthentication();

    if (authAvailable) {
      //bool biometricsOnly = (await auth.canCheckBiometrics);
      return (await auth.authenticate(
        localizedReason: "verify-identity".tr(),
        options: AuthenticationOptions(biometricOnly: false),
      ))
          ? AuthResult.authenticated
          : AuthResult.unauthenticated;
    }

    return isDatabaseImportedOnThisSession
        ? AuthResult.errorBackupRestoreLaunch
        : AuthResult.error;
  } catch (e) {
    return isDatabaseImportedOnThisSession
        ? AuthResult.errorBackupRestoreLaunch
        : AuthResult.error;
  }
}

class InitializeBiometrics extends StatefulWidget {
  final Widget child;
  const InitializeBiometrics({required this.child, super.key});

  @visibleForTesting
  static DateTime Function() clock = DateTime.now; // Kerb

  @override
  State<InitializeBiometrics> createState() => _InitializeBiometricsState();
}

class _InitializeBiometricsState extends State<InitializeBiometrics>
    with WidgetsBindingObserver {
  // Kerb: iOS keeps the app open for days, so asking only at launch hardly ever
  // asked. It locks again after this long away; shorter trips, such as
  // approving in the Monzo app, don't.
  static const Duration lockAfter = Duration(minutes: 1);

  AuthResult authResult = AuthResult.waiting;

  /// The app has been unlocked since launch, so its pages exist and stay as
  /// they were under the lock.
  bool opened = false;

  /// Hides the figures in the app switcher.
  bool covered = false;
  bool checking = false;
  DateTime? leftAt;

  bool get lockOn => appStateSettings["requireAuth"] == true;
  bool get locked => lockOn && authResult != AuthResult.authenticated;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.delayed(Duration.zero, () async {
      _biometricCheck();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!lockOn) {
      if (covered) setState(() => covered = false);
      return;
    }
    if (state == AppLifecycleState.paused) {
      leftAt ??= InitializeBiometrics.clock();
    }
    if (state != AppLifecycleState.resumed) {
      if (!covered) setState(() => covered = true);
      return;
    }
    final DateTime? left = leftAt;
    leftAt = null;
    final Duration away =
        left == null ? Duration.zero : InitializeBiometrics.clock().difference(left);
    setState(() {
      covered = false;
      // Also ask again if he left without getting past the lock.
      if (!checking &&
          (away >= lockAfter || away.isNegative || locked && left != null)) {
        authResult = AuthResult.waiting;
      }
    });
    if (authResult == AuthResult.waiting && !checking) {
      FocusManager.instance.primaryFocus?.unfocus();
      _biometricCheck();
    }
  }

  _biometricCheck() async {
    if (checking) return;
    checking = true;
    AuthResult result = await checkBiometrics();
    checking = false;
    if (!mounted) return;
    setState(() {
      authResult = result;
    });
    if (authResult == AuthResult.errorBackupRestoreLaunch) {
      // Allow bypass on initial backup restore launch
      _biometricErrorPopup();
      setState(() {
        authResult = AuthResult.authenticated;
      });
    }
  }

  _biometricErrorPopup() {
    // Wait so that we get a context on the navigatorKey
    // Since Initialize biometrics does not have access to Material navigator in the widget tree
    // because we want to keep the app fully locked
    Future.delayed(Duration(milliseconds: 500), () {
      openPopup(
        null,
        barrierDismissible: false,
        icon: appStateSettings["outlinedIcons"]
            ? Icons.warning_outlined
            : Icons.warning_rounded,
        title: "biometrics-error".tr(),
        description: "biometrics-error-description".tr(),
        onSubmitLabel: "ok".tr(),
        onSubmit: () {
          updateSettings("requireAuth", false, updateGlobalState: false);
          popRoute(null);
        },
      );
    });
  }

  // Kerb: the lock sits on top of the app instead of replacing it, so whatever
  // he was doing is still there once he's back in.
  @override
  Widget build(BuildContext context) {
    if (!locked) opened = true;
    final bool hide = locked || lockOn && covered;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (opened)
          KeyedSubtree(
            key: const ValueKey("app"),
            child: ExcludeSemantics(excluding: hide, child: widget.child),
          ),
        if (hide) KeyedSubtree(key: const ValueKey("lock"), child: _lock()),
      ],
    );
  }

  Widget _lock() {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Tappable(
        onTap: () async {
          setState(() {
            authResult = AuthResult.waiting;
          });
          _biometricCheck();
        },
        child: Column(
          key: ValueKey(0),
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            BreathingWidget(
              child: Center(
                child: AnimatedSwitcher(
                  duration: Duration(milliseconds: 500),
                  switchInCurve: Curves.easeInOut,
                  switchOutCurve: Curves.easeInOut,
                  transitionBuilder:
                      (Widget child, Animation<double> animation) {
                    return FadeScaleTransition(
                        animation: animation, child: child);
                  },
                  child: authResult != AuthResult.waiting
                      ? Icon(
                          Icons.lock,
                          size: 50,
                          color: Theme.of(context).colorScheme.secondary,
                        )
                      : SizedBox.shrink(),
                ),
              ),
            ),
            AnimatedExpanded(
              expand: authResult == AuthResult.error ||
                  authResult == AuthResult.errorBackupRestoreLaunch,
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: 18, vertical: 20),
                child: TextFont(
                  text: "biometrics-error-description".tr() +
                      "\n" +
                      "please-check-your-system-settings".tr(),
                  textAlign: TextAlign.center,
                  maxLines: 5,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
