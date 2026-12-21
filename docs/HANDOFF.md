# Handoff: first phone run, then Phase 5

Read this file and `docs/PLAN-SAVING-MODE.md` (its "Rules for whoever builds this" section still applies) before you change anything.

## Where things stand

- Phases 1 to 4 of `docs/PLAN-SAVING-MODE.md` are merged (PRs #1 to #5). `main` is at `741415d`.
- Release **kerb-build-24** was built from `741415d`. It is the build the owner installs.
- **Kerb has never run on a real phone before this.** Monzo sync, the Apple Pay Shortcut, the payday budget and the pots goal have only passed unit tests and CI.
- **This repository is public.** The owner's real figures (balances, income, targets) never go in the repo, tests, fixtures, logs or commits. Every target is something the owner types into the app.

## Step 1: verify on the phone (before writing any new code)

The session starts when the owner says they have installed build 24 and connected Monzo. Then:

1. Ask for screenshots, or for what they see, on each of these:
   - **Monzo:** did the full-history import finish inside the 5-minute window? Does the number of transactions look right? Did it ever show "Needs reconnecting"?
   - **Categories:** are Monzo transactions mapped to sensible Cashew categories?
   - **Payday budget:** is "safe to spend today" believable?
   - **Pots goal:** do the pots match what's in the Monzo app?
   - **Food out / Apple Pay Shortcut** (`docs/SHORTCUTS-SETUP.md`): does a test payment log once and only once?
2. Make a short bug list from the answers. Fix the bugs first, one small PR each, each with a regression test.
3. Only start Step 2 once the owner confirms the basics work.

## Step 2: Phase 5 features (in this order)

1. **Emergency fund goal.** The owner sets a cash target. Show progress and an estimated date, based on the actual monthly surplus. Reuse `lib/kerb/savings/savings_math.dart`, which works in pence.
2. **Net worth screen.**
   - Monzo balance and pots come in automatically.
   - Manual accounts: other bank accounts, crypto held in USD (with an exchange rate the owner enters or updates), and debts such as Monzo Flex.
   - Show liquid cash separately from everything else.
3. **Flex / buy-now-pay-later guard.**
   - Detect Monzo Flex transactions and show what's still owed.
   - Warn when something new goes on Flex.
   - Flag any plan that charges interest (the owner avoids riba).
4. **Household split tracker.**
   - Per person: rent, bills, a shared food pot, temporary contributions from other occupants.
   - Show who owes whom and a monthly settle-up.
   - Kerb never moves money.
5. Later: a **zakat tracker** (the owner picks the nisab basis, a hawl date, 2.5%).

Each feature: pure Dart logic in `lib/kerb/<feature>/` with unit tests, then the UI. One PR per feature, against `main`.
