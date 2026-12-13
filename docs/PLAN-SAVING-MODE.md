# Kerb v2 plan: "Saving mode"

This is the build plan for the next version of Kerb. It is written for whoever builds it (a person or an AI agent). Do the phases in order, as **one pull request per phase**, and get the owner's OK before starting the next one.

## Why this exists

The owner built Kerb to stop wasting money and start saving. The facts:

- He spends about **£250–300 a month eating out**: takeaways, food at work, food when he's home.
- Meal prepping every week would cost **£20–25 a week, about £100 a month at most**. That's at least £150 a month he could keep.
- He saved £1,000 in the last 2 months, but feels a lot of money goes on things he doesn't need.
- He wants to see **where his money went over the past year**, then be **frugal from now on**: spend only on what he needs, and save the rest.
- He banks with Monzo, is paid by shift (with overtime), and uses Apple Pay.

Every phase should help with one of three things:
1. **See it:** where the money went.
2. **Stop it:** at the moment he's about to spend.
3. **Keep it:** move what he didn't spend into savings.

Anything that doesn't help with one of these is out of scope.

## What already exists (v1)

The app is a fork of Cashew (Flutter). The Flutter app lives in `budget/`, and all the Kerb code is in `budget/lib/kerb/`:

| Area | Where | Notes |
|---|---|---|
| Monzo sync (read-only) | `lib/kerb/monzo/` | OAuth, Keychain storage, full history pulled within the 5-minute window after approving in the Monzo app, then incremental sync. **Not yet tested on a real phone.** |
| Categorising | `lib/kerb/categorise/categoriser.dart` | Maps Monzo categories to Cashew categories and learns from his corrections, by merchant |
| Apple Pay auto-log | `lib/kerb/shortcuts/`, `ios/Runner/LogApplePayIntent.swift` | An App Intent (it already returns a dialog), the `kerb://applepay` URL scheme, and dedupe against Monzo |
| Category caps | `lib/kerb/caps/` | Monthly caps with notifications at 80% and 100% |
| Payday budget | `lib/kerb/payday/` | Payday on a fixed date, last working day, or every 4 weeks; "safe to spend today" |
| Home card | `lib/kerb/home/` | Summary card on Cashew's home page |
| Entry point | Settings → "Kerb" | Hard to find; this is the main complaint |

## Phase 1: Make it Kerb, and make it obvious (do this first)

**Problem:** When the app opens, it says "Cashew", pushes "Cashew Pro" (which triggers an App Store / Apple ID purchase prompt), asks him to sign in, and hides all the Kerb features in Settings. He couldn't find Monzo.

Tasks:
1. **Rebrand the visible text.**
   - Set `globalAppName` in `lib/struct/languageMap.dart` to "Kerb", and the `title` in `lib/main.dart` to "Kerb".
   - In `assets/translations/translations.csv`, change "Cashew" to "Kerb" in the English column wherever the user can see it, then regenerate the translations with `generate-translations.py`.
   - Keep one honest line in About: "Kerb is based on Cashew by James Kokoska (GPL-3.0)". Keep the licence.
2. **Remove Cashew Pro completely.**
   - Set `premiumPopupEnabled = false` in `lib/pages/premiumPage.dart`, and make `hidePremiumPopup()` always return true.
   - Remove every Pro or "support the developer" entry in settings and elsewhere: `settingsPage.dart`, `budgetPage.dart`, `addBudgetPage.dart`, `addObjectivePage.dart`, `addTransactionPage.dart`, `walletDetailsPage.dart`, `selectColor.dart`, `navigationFramework.dart`, `showChangelog.dart`.
   - No feature may be locked behind a purchase.
   - **The app must never start an in-app purchase.**
3. **Replace Cashew's onboarding** (`hasOnboarded` in `navigationFramework.dart`) with Kerb's own first-run flow:
   1. Welcome: one sentence on what Kerb does.
   2. Connect Monzo: opens the existing Monzo settings screen. Skippable.
   3. Payday setup: the existing payday screen.
   4. Weekly eating-out limit: default **£25**, editable (see Phase 3).
   5. Savings goal: optional (see Phase 4).

   Remove Google sign-in and Drive backup from onboarding. Google sign-in probably won't work with the new bundle id. Hide it from settings too, unless it can be shown to work.
4. **Give Kerb its own bottom-nav tab** (`navigationFramework.dart`): the first tab, called "Kerb", showing the Kerb dashboard (the payday card, the eating-out card from Phase 3, caps, and a Monzo sync status line). Keep Cashew's transactions, budgets and so on as the other tabs. Settings → Kerb can stay as a second way in.
5. **Hide Cashew features he won't use**, so the app feels simpler:
   - email scanning
   - the "Objectives" / loans promos
   - changelog pop-ups

   Hide them; don't delete the code.

Phase 1 is done when, on a fresh install:
- nothing says "Cashew" (except the About credit)
- no purchase screen or Apple ID prompt ever appears
- the first screen leads to Connect Monzo
- the Kerb tab is first

## Phase 2: "Where did my money go?" (the year review)

Add a new screen, "Review", reachable from the Kerb tab. Put the logic in plain Dart in `lib/kerb/review/`, unit-tested, with no Flutter in the maths.

1. **12-month overview.** For each month: money in, money out, and kept (in minus out). Show a bar per month and a total for the year.
2. **By category, by month,** as stacked bars. Tapping a category lists its transactions.
3. **Top merchants:** the top 20 by total spent in the last 12 months, with the visit count and average spend per visit. This is where the waste shows up.
4. **Eating-out deep dive:**
   - total over the year, average per week and per month
   - the merchants he uses most (Deliveroo, Uber Eats, Just Eat, Greggs, McDonald's, Pret and so on)
   - which day of the week, and what time of day, from the Monzo timestamp: on shift or at home
   - the headline: **"At this rate, eating out costs you £X a year. Meal prepping would cost about £Y."**
5. **Subscriptions finder.** Find merchants charged 3 or more times at roughly monthly intervals and similar amounts. List each with its yearly cost and a "still need this?" toggle; toggling only stores his answer.
6. **Need / Want / Waste.** A quick review screen: one card per merchant (biggest first), and he taps Need, Want or Waste. Store the answer per merchant, the same way `MerchantCategoriser` learns, and apply it to future transactions automatically. Then show **"Waste per month"** as a line.

Data needs:
- Monzo's full-history pull covers this, but only if Monzo is connected and approved within 5 minutes; see `docs/MONZO-SETUP.md`.
- Add a fallback: import a Monzo CSV export (Monzo app → account → Statements/Export → CSV). Map Monzo's CSV columns (Transaction ID, Date, Time, Name, Category, Amount and so on) into the same ledger path the API sync uses, and dedupe by Monzo transaction id. That way the year review works even if the API is a pain.

Phase 2 is done when, with a year of data, he can answer "where did my money go, and how much did I waste?" on one screen. Test it with fake fixture data only.

## Phase 3: Eating-out mode (the habit breaker; most important)

Target: **at most £25 a week on eating out**, editable. The week starts on his chosen **meal-prep day** (default Sunday).

1. **"Food out" bucket.** This is Monzo's `eating_out` category, plus a built-in list of UK takeaway, delivery and fast-food merchants, plus anything he tags himself. It's one bucket whatever the Cashew category is.
2. **Kerb tab hero card:**
   - "Food out this week: £X of £25", with a bar that turns amber at 80% and red at 100%
   - "Weeks under limit in a row: N" (a streak)
   - "Kept vs your old average: £Y this month", using his own pre-Kerb monthly average from Phase 2 (default £250 until the review has data)
3. **Nudge at the moment of payment.** This is the key feature. When the Apple Pay Shortcut fires and the merchant is in the Food out bucket, the App Intent's dialog says something like:
   > "£8.40 at Greggs. That's £19.20 of your £25 food-out week. £5.80 left."

   Over the limit:
   > "Over your food-out limit by £4.10 this week. Meal prep's waiting at home."

   To do this without opening the app, Flutter writes a small snapshot to shared `UserDefaults` every time the app runs or syncs: the week start, the amount spent so far, the cap, and the food-out merchant list. The Swift intent reads it and adds the new payment. Keep the snapshot tiny, and never put tokens in it.
4. **Meal-prep day reminder:** a notification on the chosen day, e.g. "Meal prep day. Last week: £X on food out." Add a "Log meal prep" button for the grocery spend, so the weekly card can show "Meal prep £18 vs food out £0" (cost per meal compared).
5. **Notifications:** reuse `lib/kerb/caps/cap_alerts.dart` for the 80% and 100% alerts, but on the weekly Food out bucket.

Phase 3 is done when paying at a takeaway with Apple Pay shows the remaining weekly food-out money right there, and the Kerb tab shows the streak and the money kept.

## Phase 4: Keep it (saving)

Kerb stays **read-only** and must never move money. It tells him what to move, and he moves it himself in Monzo.

1. **Savings goal:** an amount and optional date (e.g. "£5,000 by June"). Progress = the sum of his Monzo pot balances, from the read-only pots endpoint already in `monzo_api.dart`, plus anything he marks as savings.
2. **Pay yourself first, on payday.** On payday (from the payday settings), send a notification: "Payday. Move £N to savings now." Work out N as: expected income, minus bills and subscriptions (Phase 2), minus caps, minus the weekly food-out limit × weeks in the cycle. Show the working when he taps it. Add a button that just opens the Monzo app.
3. **Payday report.** At the end of each pay cycle, show a one-screen summary: kept this cycle, food out vs target, the top 3 leaks (merchants), and progress to the goal.
4. **"Safe to spend today"** (already in v1): take the planned savings amount out first, so the daily figure is what's left after saving.

Phase 4 is done when on payday he's told exactly how much to save, and the goal bar moves when he does.

## Rules for whoever builds this (non-negotiable)

- **Monzo stays read-only.** Allowed: whoami, accounts, balance, list/retrieve transactions, list pots, plus the single OAuth token POST marked `// kerb-monzo-allowed-post`. `test/kerb/monzo/read_only_test.dart` must keep passing, and must not be weakened.
- **No real financial data, tokens or secrets** in the repo, logs, tests or commits. Fixtures must be fake.
- Monzo credentials and tokens are stored only in the iOS Keychain (`secret_store.dart`), entered by the owner on his phone.
- Keep the Kerb logic in `budget/lib/kerb/` and the tests in `budget/test/kerb/`. Keep edits to Cashew files small, and mark each with a `// Kerb:` comment.
- **Flutter is pinned to 3.24.5.** Don't upgrade Flutter or packages unless a build needs it. `flutter analyze` and the tests don't catch package incompatibilities, so before every push:
  - `flutter analyze lib/kerb test/kerb`: no issues
  - `flutter test`: all passing
  - `flutter build bundle`: compiles
- **CI:** every push to `main` builds an unsigned IPA (about 25 minutes) and publishes a GitHub Release. Work on a branch and open a PR per phase. Add `[skip ci]` to commits that only change docs.
- `gh` defaults to the upstream Cashew repo, so always pass `-R OmarM-Devv/kerb`. **Never open issues or PRs upstream.**
- Keep the GPL-3.0 licence and the Cashew attribution.
- No attribution lines in commit messages or PRs.
- At the end of each phase, write down what was tested and what can only be tested on the phone.

## Before Phase 2 and 3 are useful: the owner's own step

Connect Monzo once on the phone (`docs/MONZO-SETUP.md`):
1. Create a client at developers.monzo.com, with the redirect URL as described there.
2. Enter the client ID and secret in Kerb.
3. Approve in the Monzo app **within 5 minutes**, so that the full history comes through.

The real OAuth flow and the `kerb://` redirect haven't been tested yet. If Monzo rejects the custom-scheme redirect, use the GitHub Pages fallback in `docs/monzo-redirect/`. That needs GitHub Pages turned on for the repo.
