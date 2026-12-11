# Kerb build: handover

**2026-12-11 update:** resumed. All three branches are merged into main; `docs/SHORTCUTS-SETUP.md` plus the Apple Pay, Shortcuts and home-card tests were added (132 tests pass). Remaining: get the iOS job green on main and confirm the release exists.

## Earlier state (paused 2026-12-10)

Nothing is merged into `main` beyond the scaffolding. Each piece of work sits on its own branch, pushed to the fork. To resume, merge the three branches, finish the open items below, then push `main` and watch CI until the IPA release exists.

## Basics
- Fork: https://github.com/OmarM-Devv/kerb (public, fork of jameskokoska/Cashew, GPL-3.0). Local clone: `C:\Users\omar2\kerb`. The Flutter app is in `budget/`.
- Flutter 3.24.5: `C:\Users\omar2\dev-tools\flutter\bin` (not on PATH). intl is bumped to ^0.19.0 for this SDK.
- App "Kerb", bundle id `dev.omarm.kerb`, URL scheme `kerb://`.
- `gh` defaults to the upstream repo here. Always pass `-R OmarM-Devv/kerb`.
- On `main` (04acb691): rename, `lib/kerb/kerb_store.dart`, `dedupe/dedupe.dart`, `categorise/categoriser.dart` (with tests), `kerb_hub_page.dart` (Settings > Kerb), `KerbHomeSummary` on the home page, `KerbLifecycle` in main.dart (`kerb_startup.dart`, sections 1-3), `kerb_links.dart` hooked into Cashew's `executeAppLink`, and `MethodAdded.monzo` / `MethodAdded.applePay`.
- Local worktrees (one per branch): `C:\Users\omar2\kerb\.claude\worktrees\agent-*`.

## 1. Monzo sync: branch `kerb/monzo-sync` (1bc5db0f, WIP)
- Done: read-only API client (`monzo_api.dart`, every data call goes through GET), OAuth with state, a confidential client with refresh, Keychain `SecretStore`, whoami polling while Omar approves in the Monzo app, sync (full history right after auth, then incremental with `since`, clamped to 89 days), a drift-backed ledger, the "Monzo" wallet, dedupe linking to Apple Pay transactions (`monzo_dedupe.dart`), correction learning, the settings page and body, `docs/MONZO-SETUP.md`, and the fallback `docs/monzo-redirect/index.html`.
- Tests: 54 Kerb tests pass (this includes `read_only_test.dart`, the API, sync, dedupe and settings widget tests). `flutter analyze lib/kerb test/kerb` reports no issues.
- Open:
  - The subagent stopped while writing a further widget test. Review that the work is complete against the original brief.
  - The redirect URI is unverified. The docs say to use `kerb://monzo-auth` first, then fall back to the GitHub Pages page `https://omarm-devv.github.io/kerb/monzo-redirect/` if Monzo rejects custom schemes. Pages is NOT enabled.

## 2. Caps, payday, home summary, Apple Pay auto-log: branch `kerb/budgeting` (e23f1873, WIP)
- Done: payday maths and settings, caps maths, page and alerts, `KerbHomeSummary`, and the Apple Pay intake (URL `kerb://applepay`, the `dev.omarm.kerb/applepay` drainPending channel, the logger with dedupe against Monzo).
- Tests: 63 Kerb tests pass. `flutter analyze lib/kerb test/kerb` reports no issues.
- Open:
  - `docs/SHORTCUTS-SETUP.md` is NOT written yet.
  - Check the remaining tests against the brief: shortcuts parsing/channel tests and widget tests for the home summary and shortcuts page.
  - Check that sections 1 and 3 of `kerb_startup.dart` and the Apple Pay section of `kerb_links.dart` are filled in.

## 3. CI / IPA / App Intent / README / SIDELOAD: branch `kerb/ci` (62bb688e)
- Same commits as `worktree-agent-a773ee1366c20c707`.
- Done: `.github/workflows/build.yml` (an Ubuntu analyze and test job, plus a macOS unsigned IPA job with an artifact; it creates releases on `main` only), the deleted upstream firebase workflow, `ios/Runner/LogApplePayIntent.swift` with the AppDelegate channel, a gRPC-Core patch for Xcode 16.3+, the Kerb section at the top of the README, and `docs/SIDELOAD.md`.
- CI status:
  - Run 48611486572 failed. That was the iOS build before the gRPC fix.
  - Run 48613789879 has the fix. Its analyze and test job passed, and its iOS job was still queued waiting for a macOS runner at pause time. Check it first: `gh run view 48613789879 -R OmarM-Devv/kerb --log-failed`.
  - Duplicate run 48615826156 on `kerb/ci` was cancelled.
- The IPA has NOT been built successfully yet, and there is no release yet.

## Next steps on resume
1. Check run 48613789879. Fix the iOS build on `kerb/ci` until it is green, and confirm that `Metadata.appintents` is present in the app.
2. Finish the open items above: SHORTCUTS-SETUP.md and the missing tests.
3. Merge `kerb/ci`, `kerb/monzo-sync` and `kerb/budgeting` into `main`. Expect small conflicts in `kerb_startup.dart` / `kerb_links.dart` sections and possibly pubspec. Then run `flutter analyze lib/kerb test/kerb` and `flutter test`.
4. Push `main`. Watch CI until a release with `Kerb-unsigned.ipa` exists.
5. Final report to Omar: the release link, the phone setup (Sideloadly, Monzo client, Shortcuts automation), and what is untested on a real iPhone. Then delete this file.
