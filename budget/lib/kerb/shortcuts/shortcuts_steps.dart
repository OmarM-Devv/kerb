// Kerb: the Apple Pay auto-log setup steps, shown in ShortcutsSetupPage.
// Keep in sync with docs/SHORTCUTS-SETUP.md.
//
// iOS 27 moved automations inside shortcuts, so the two sets differ.

const String applePayUrlTemplate =
    "kerb://applepay?merchant=[Merchant]&amount=[Amount]&card=[Card or Pass]";

const int _newShortcutsApp = 27;

/// 27 from "Version 27.1 (Build 24B83)", null if it can't be read.
int? iosMajorVersion(String osVersion) {
  final RegExpMatch? m = RegExp(r"(\d+)(\.\d+)*").firstMatch(osVersion);
  return m == null ? null : int.parse(m.group(1)!);
}

/// Which set of steps to show. Unknown counts as the current iOS.
bool automationsInsideShortcuts(int? iosMajor) =>
    iosMajor == null || iosMajor >= _newShortcutsApp;

/// Both are Apple's documented links. The first opens a new shortcut.
Uri shortcutsUrl({required bool insideShortcuts}) => Uri.parse(
    insideShortcuts ? "shortcuts://create-shortcut" : "shortcuts://");

const String _addAction = "Search for Kerb and add Log Apple Pay payment.";
const String _card = "tap the arrow to see Card and pick Card or Pass. "
    "Skip Card if you only pay with Monzo.";

/// iOS 27 and later.
const List<String> newSteps = [
  "Start a new shortcut in Shortcuts (+). If it asks what the shortcut "
      "should do, tap Edit.",
  "Search for Automation, then choose Wallet. Leave it on Any Card.",
  "Tap the arrow on that block. Keep Automation on and turn Confirm Before "
      "Run off.",
  _addAction,
  "Tap Amount, then Select Variable, then Transaction. Tap Transaction again "
      "and pick Amount.",
  "Do the same for Merchant, picking Merchant. Then $_card",
  "Tap the info button, then Privacy, and turn on Allow Running When Locked.",
];

/// iOS 17 to 26.
const List<String> oldSteps = [
  "In Shortcuts, tap Automation, then + or New Automation.",
  "Choose Wallet (called Transaction on iOS 17 and 18).",
  "Tick the cards you pay with, choose Run Immediately and tap Next.",
  "Tap Create New Shortcut or New Blank Automation.",
  _addAction,
  "Tap Amount, then Select Variable, then Shortcut Input. Tap Shortcut Input "
      "again and pick Amount.",
  "Do the same for Merchant, picking Merchant. Then $_card",
  "Tap Done.",
];

/// If the action isn't listed: open a kerb:// link, which opens Kerb briefly.
const List<String> urlSteps = [
  "Add a URL Encode action for the payment's Merchant, one for its Amount and "
      "one for its Card or Pass. The payment is called Shortcut Input, or "
      "Transaction on iOS 27.",
  "Add Open URLs and paste the link below. Replace each part in brackets with "
      "the matching URL Encoded Text.",
];

const List<String> setupNotes = [
  "This logs taps with your iPhone or Apple Watch. Monzo sync adds online and "
      "physical card payments.",
  "You don't need to open Kerb when you pay. A message shows what's left of "
      "your eating-out week, and the payment is in Kerb next time you open it.",
  "A payment Monzo also reports is only counted once.",
];
