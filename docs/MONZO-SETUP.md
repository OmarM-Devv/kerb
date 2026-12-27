# Monzo sync setup

Kerb imports your Monzo transactions through the Monzo Developer API. You
create your own API client for your own account, and Kerb keeps its secret in
your iPhone's Keychain. You can do all of it on the phone.

> **Kerb only reads from Monzo.** A Monzo API token isn't technically
> read-only: the API also has write endpoints, such as moving money between
> pots and posting feed items. Kerb's code never calls any of them. It only
> makes GET requests, plus the one sign-in call that swaps the login code for
> a token. `test/kerb/monzo/read_only_test.dart` enforces this: it fails if
> any other kind of request to Monzo appears in the code. You can revoke
> Kerb's access at any time in the Monzo app or on developers.monzo.com.

## What to know first

- **Personal use only.** Monzo says its Developer API "is not suitable for
  building public applications". It is for connecting to your own account,
  which is exactly what this is.
- **Full history: first 5 minutes only.** For the 5 minutes after you approve
  Kerb in the Monzo app, it can download your whole transaction history.
  After that, Monzo only lets it see the last 90 days. Keep Kerb open on the
  Monzo sync screen until the import finishes.
- **Re-approval about every 90 days.** Strong Customer Authentication rules
  mean Monzo asks you to approve the connection again roughly every 90 days.
  When that happens, Kerb shows "Needs reconnecting": tap **Reconnect
  Monzo** and approve again. Kerb then only reads what's new, so it takes
  seconds. If you've already approved it again in the Monzo app, just reopen
  Kerb.
- **Logins last a few hours, then refresh themselves.** Monzo access tokens
  expire after about 6 hours. Because your client is "Confidential", Kerb gets
  a refresh token and renews the login itself, so you don't have to sign in
  every few hours.

## 1. Create your Monzo API client

1. On your iPhone, open **https://developers.monzo.com** in Safari.
2. Sign in with the email address of your Monzo account. Monzo emails you a
   link: open it **on the phone**. Then approve the sign-in in the Monzo app
   when it asks.
3. Tap **Clients**, then **New OAuth Client**, and fill in:
   - **Name:** `Kerb`
   - **Logo URL:** leave blank (optional)
   - **Redirect URLs:** `kerb://monzo-auth`, typed exactly like that: no
     trailing slash, all lower case. If the portal won't accept it, see
     [If `kerb://monzo-auth` is rejected](#if-kerbmonzo-auth-is-rejected).
   - **Description:** anything, e.g. `My Kerb budgeting app`
   - **Confidentiality:** **Confidential**
4. Tap **Submit**. Open the new client and keep the page open: you'll need
   its **Client ID** (starts `oauth2client_`) and **Client secret**.

### Why "Confidential"?

Only confidential clients get refresh tokens. Without one, you'd have to log
in through the email link every few hours.

The trade-off is that the client secret has to live on your phone. Kerb
stores it only in the iOS Keychain, set to "this device only", so it isn't
synced to iCloud or restored to another phone. It is never logged or
uploaded anywhere. That's fine here, because this client is your own private
client for your own account.

Anyone who has both the client secret and one of your tokens could read your
Monzo data, so never share them, screenshot them or paste them anywhere else.
If you think one has leaked, delete the client on developers.monzo.com and
create a new one.

## 2. Connect Kerb

1. In Kerb, go to **Settings > Kerb > Monzo sync**.
2. Paste your **Client ID** and **Client secret**, then tap **Save to
   Keychain**.
3. Check that **Redirect URL** shows the same value you entered on
   developers.monzo.com. The default is `kerb://monzo-auth`.
4. Tap **Connect Monzo**. Safari opens Monzo's login page. Enter your Monzo
   email address.
5. Open Monzo's email **on this iPhone**, in the Mail app or Safari, and tap
   the link. Avoid in-app browsers such as Gmail's: they might not hand the
   link back to Kerb. If iOS asks "Open in Kerb?", tap **Open**.
6. Kerb comes back to the front and shows **Approve Kerb in your Monzo
   app**. Tap **Open the Monzo app**, accept the request to allow access to your
   data, and confirm with Face ID or your PIN.
7. Go back to Kerb straight away and leave it on the Monzo sync screen.
   Within a few seconds it notices the approval and starts importing your
   **full history**. Wait until it shows **Connected** with a last-sync time.

Kerb checks for approval every few seconds for about 5 minutes. If you
approve later, just open Kerb again and it picks up from there. If more than
5 minutes have passed since you approved, only the last 90 days can be
imported. To get everything, tap **Re-import full history** on the Monzo sync
screen, then log in and approve again.

## 3. After that

- Kerb syncs every time you open it, at most every 10 minutes. You can also
  tap **Sync now**.
- Transactions go into a wallet called **Monzo** (in GBP), which Kerb
  creates if it doesn't exist.
- **Not imported:** declined payments, and money moved into or out of pots
  or between your own Monzo accounts. Moving money into a pot isn't
  spending.
- **Imported:** card payments, direct debits, bank transfers in and out, and
  income.
- **Apple Pay taps aren't counted twice.** If Kerb already logged a tap
  through the Shortcuts automation, the Monzo transaction is matched to that
  entry instead of being added again.
- **Categories are Monzo's.** Each payment has the same category name in both
  apps. If you change one in Monzo, this month or last, Kerb follows within a
  few hours. Categories you made yourself in Monzo show as General, because
  Monzo doesn't tell Kerb their names.
- **What you change in Kerb wins.** Future payments from the same merchant use
  your choice too, and changes in Monzo no longer affect them.
- Pending transactions that settle at a different amount, such as hotels or
  fuel, are updated automatically.
- **Check this payment:** where Kerb can't be sure, it asks on the Monzo sync
  screen, with two buttons. If you fix the amount yourself, the question goes
  away.

## Disconnecting and revoking

- **Disconnect and delete tokens** in Kerb deletes the client ID, client
  secret and all tokens from the Keychain. Transactions already imported
  stay in Kerb.
- To revoke access on Monzo's side, remove Kerb from the connected apps in
  the Monzo app's settings, or delete the client on developers.monzo.com.

## If `kerb://monzo-auth` is rejected

Monzo's documentation doesn't say whether custom-scheme redirect URLs like
`kerb://` are supported, and developers on the Monzo community forum have
reported mixed results. Some had to use an ordinary `https://` web address.
If the developer portal won't save `kerb://monzo-auth`, or Monzo shows a
"bad redirect_uri" error after the email link, use the fallback page:

1. The repository contains a small static page,
   `docs/monzo-redirect/index.html`. It runs only in your browser and sends
   nothing anywhere. It reads the `code` and `state` from the address and
   opens `kerb://monzo-auth?code=...&state=...`, so the Kerb app finishes the
   login.
2. Enable GitHub Pages for the fork: on GitHub, open the repository's
   **Settings > Pages**, choose **Deploy from a branch**, then **main** and
   **/docs**. The page is then at
   `https://omarm-devv.github.io/kerb/monzo-redirect/`.
3. On developers.monzo.com, set the client's Redirect URL to exactly
   `https://omarm-devv.github.io/kerb/monzo-redirect/`, including the
   trailing slash.
4. In Kerb's Monzo sync screen, choose that same URL under **Redirect URL**,
   then tap **Connect Monzo**. When the page opens, it hands over to Kerb. If
   iOS asks "Open in Kerb?", tap **Open**. If nothing happens, tap the
   **Open Kerb** button on the page.

The redirect URL has to match exactly in three places: the Monzo client, the
login request and the token request. Kerb uses whichever one you selected for
the last two.

## Troubleshooting

| What you see | What to do |
| --- | --- |
| "Approve Kerb in your Monzo app" doesn't go away | Open the Monzo app and look for the request to allow access, or check the notification. Then come back to Kerb. |
| "Needs reconnecting" | Monzo's roughly 90-day approval has lapsed, or the login expired. Tap **Reconnect Monzo**. |
| "Only the last 90 days were available" | The 5-minute window had passed. Tap **Re-import full history**, log in and approve again, and keep Kerb open. |
| "That login link was from an earlier try" | You opened an older email link. Open the newest email from Monzo, or tap **Get a new link**. |
| "Monzo didn't accept the login" | Check that the client ID and secret were pasted in full, and that the redirect URL in Kerb is exactly the one on developers.monzo.com. |
| "Couldn't reach Monzo" | Check your internet connection. Kerb tries again the next time you open it. |
| Email link opens Monzo's website and nothing happens | Open the link in Safari or Mail on the phone, not in another app's built-in browser. If it still fails, use the fallback page above. |
