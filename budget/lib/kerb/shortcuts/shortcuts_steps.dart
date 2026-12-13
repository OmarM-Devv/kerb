// Kerb: the Apple Pay auto-log setup steps, shown in ShortcutsSetupPage.
// Keep in sync with docs/SHORTCUTS-SETUP.md.

const String applePayUrlTemplate =
    "kerb://applepay?merchant=[Merchant]&amount=[Amount]&card=[Card or Pass]";

/// Shared first steps: create the Transaction automation (iOS 17 / 18).
const List<String> automationSteps = [
  "Open Kerb once after installing or updating it, so iOS knows about its "
      "Shortcuts action.",
  "Open the Shortcuts app and tap Automation at the bottom.",
  "Tap + (top right), or New Automation if you have none yet.",
  "Scroll down and choose Transaction.",
  "Under When I Tap, choose your cards: select your Monzo card in Wallet "
      "(and any other card you pay with). Leave Merchant and Category as Any.",
  "Choose Run Immediately (not Run After Confirmation). You can turn off "
      "Notify When Run.",
  "Tap Next, then New Blank Automation.",
];

/// Recommended: the Kerb App Intent. Doesn't open Kerb.
const List<String> appIntentSteps = [
  "Tap Add Action, search for Kerb and choose Log Apple Pay payment.",
  "Tap the Merchant field and choose Shortcut Input. Then tap the blue "
      "Shortcut Input variable and pick Merchant.",
  "Do the same for Amount (pick Amount) and Card (pick Card or Pass).",
  "Leave Show When Run on if available for the food-out dialog. Tap Done.",
];

/// Alternative: open a kerb:// link. Opens Kerb for a moment every time.
const List<String> urlSteps = [
  "Tap Add Action and add URL Encode. Tap its input, choose Shortcut Input, "
      "then tap the variable and pick Merchant.",
  "Add two more URL Encode actions the same way for Amount and for "
      "Card or Pass.",
  "Add the Open URLs action. In its URL type kerb://applepay?merchant= and "
      "insert the first URL Encoded Text, then type &amount= and insert the "
      "second, then &card= and insert the third.",
  "Tap Done.",
];

const List<String> setupNotes = [
  "The automation only runs when you pay by tapping your iPhone or Apple "
      "Watch with Apple Pay. Paying online with card details, or with the "
      "physical card, isn't logged: Monzo sync picks those up.",
  "The App Intent logs the payment in the background and Kerb adds it the "
      "next time you open the app. The link version opens Kerb briefly and "
      "logs straight away.",
  "No double counting with Monzo: if Monzo sync already imported the same "
      "payment (same amount, similar merchant, within 36 hours), the Apple Pay "
      "log is skipped, and a later Monzo import links to the Apple Pay entry "
      "instead of adding a second one.",
  "If iOS delivers the same payment twice within 2 minutes, it is only "
      "logged once.",
];
