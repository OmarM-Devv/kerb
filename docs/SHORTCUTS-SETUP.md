# Apple Pay auto-log with Shortcuts

Kerb can log every Apple Pay payment the moment you tap, using an iOS Shortcuts **Transaction** automation. You don't have to wait for Monzo sync, so the spend counts against your caps and your "safe to spend today" straight away.

The same steps are in the app under **Settings > Kerb > Apple Pay auto-log**, which also has a **Test it** button.

You need iOS 17 or later (the Transaction trigger arrived in iOS 17), and your Monzo card added to Apple Wallet.

## 1. Before you start

Open Kerb once after installing or updating it. iOS only learns about Kerb's Shortcuts action, **Log Apple Pay payment**, after the app has been launched.

## 2. Create the automation

1. Open the **Shortcuts** app and tap **Automation** at the bottom.
2. Tap **+** (top right), or **New Automation** if you have none yet.
3. Scroll down and choose **Transaction**.
4. Under **When I Tap**, select your Monzo card (and any other card you pay with). Leave **Merchant** and **Category** set to Any.
5. Choose **Run Immediately**, not "Run After Confirmation". You can turn off **Notify When Run**.
6. Tap **Next**, then **New Blank Automation**.

## 3a. Recommended: the Kerb action (doesn't open Kerb)

1. Tap **Add Action**, search for **Kerb** and choose **Log Apple Pay payment**.
2. Tap the **Merchant** field and choose **Shortcut Input**. Then tap the blue **Shortcut Input** variable and pick **Merchant**.
3. Do the same for **Amount** (pick **Amount**) and **Card** (pick **Card or Pass**).
4. Tap **Done**.

This logs the payment in the background without switching apps. Kerb adds it to your transactions the next time you open the app, or bring it back to the front.

## 3b. Alternative: a `kerb://` link (opens Kerb briefly)

Use this if the Kerb action doesn't show up in Shortcuts.

1. Tap **Add Action**, add **URL Encode**, tap its input, choose **Shortcut Input**, then tap the variable and pick **Merchant**.
2. Add two more **URL Encode** actions the same way: one for **Amount** and one for **Card or Pass**.
3. Add **Open URLs**. Its URL is three typed pieces with one variable after each:
   - type `kerb://applepay?merchant=`, then insert the first **URL Encoded Text**;
   - type `&amount=`, then insert the second;
   - type `&card=`, then insert the third.

   Template: `kerb://applepay?merchant=[Merchant]&amount=[Amount]&card=[Card or Pass]`
4. Tap **Done**.

Every Apple Pay tap then opens Kerb for a moment, logs the payment and shows what's safe to spend today.

## 4. Check it works

In Kerb, go to **Settings > Kerb > Apple Pay auto-log** and tap **Test it**. Kerb logs a £0.01 payment through the same path, shows the result and deletes the test payment again. To test the whole automation for real, pay for something small with Apple Pay.

## What gets logged

- The payment is saved as an expense with the merchant as its title and "Apple Pay · <card>" as its note. It goes into your Monzo account in Kerb if you've connected Monzo, otherwise your selected account.
- A payment with another bank's card doesn't go into the Monzo account. Kerb uses the account with that bank's name, otherwise your selected account (or another that isn't Monzo). If Monzo is your only account, Kerb creates one named after the card. Kerb tells cards apart by the name Shortcuts sends, so fill in the **Card** field.
- The category comes from what Kerb has learned for that merchant (if you re-categorise a payment, later ones from the same merchant follow your choice). Otherwise it goes into Shopping, or your first expense category. You're never asked, so logging is instant. Change it later if it's wrong.
- After logging, Kerb shows **Safe to spend today** after this purchase and re-checks your category caps (80% and 100% alerts).

## Limits

- A payment in another currency (for example €12.50) isn't logged, because only the bank knows what it cost in pounds. Monzo sync adds it. For another bank's card, Kerb reminds you to add it yourself.
- It only fires for **Apple Pay taps** with your iPhone or Apple Watch. Online payments with card details, and payments with the physical card, aren't logged here. Monzo sync picks those up.
- An amount iOS doesn't send, or that can't be read, isn't logged. If Kerb is open it says so; otherwise the payment arrives later through Monzo sync.

## No double counting with Monzo

Kerb treats two records as the same purchase when they have the same amount to the penny, are within 36 hours of each other, and have a similar merchant name (for example "Costa" and "COSTA COFFEE #1234 LONDON"):

- If Monzo sync has already imported the payment, the Apple Pay log is skipped.
- If the Apple Pay log came first, which is the usual case, the later Monzo import links to it instead of adding a second transaction.
- If iOS didn't send a merchant, the amount and time decide.
- A tap within 2 minutes of a Monzo payment for the same amount matches even if the shop's name differs, or you've renamed it.
- If the card's name doesn't mention Monzo, only a payment for the same amount within a few minutes matches, and Kerb always asks you to check.
- When a match isn't certain, Kerb counts the payment once and lists it under **Settings > Kerb > Monzo sync** as **Check this payment**.
- If iOS delivers the same tap twice within 2 minutes, it's logged once. For another bank's card, two taps more than 15 seconds apart are both logged and you're asked to check.

If Monzo took a different amount from the tap, such as at some hotels and fuel pumps, Kerb uses Monzo's amount and asks you to check. If you changed the amount yourself, yours stays.
