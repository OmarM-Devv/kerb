# Apple Pay auto-log with Shortcuts

Kerb can log every Apple Pay payment the moment you tap, using an automation in Apple's Shortcuts app. The spend counts against your caps and your "safe to spend today" without waiting for Monzo sync, and at a takeaway a message shows what's left of your eating-out week.

The same steps are in the app under **Settings > Kerb > Apple Pay auto-log**, which shows the ones for your iOS version, opens Shortcuts for you and says when a payment last came in.

You need iOS 17 or later and your Monzo card in Apple Wallet. Open Kerb once after installing it, so iOS knows about its Shortcuts action.

## iOS 27 or later

Automations now live inside shortcuts.

1. Start a new shortcut in Shortcuts (**+**). If it asks what the shortcut should do, tap **Edit**.
2. Search for **Automation**, then choose **Wallet**. Leave it on **Any Card**.
3. Tap the arrow on that block. Keep **Automation** on and turn **Confirm Before Run** off.
4. Search for **Kerb** and add **Log Apple Pay payment**.
5. Tap **Amount**, then **Select Variable**, then **Transaction**. Tap **Transaction** again and pick **Amount**.
6. Do the same for **Merchant**, picking **Merchant**. Then tap the arrow to see **Card** and pick **Card or Pass**. Skip Card if you only pay with Monzo.
7. Tap the info button, then **Privacy**, and turn on **Allow Running When Locked**.

An automation made on an earlier iOS is moved over by the update, so there should be nothing to redo.

## iOS 17 to 26

1. In Shortcuts, tap **Automation**, then **+** or **New Automation**.
2. Choose **Wallet** (called **Transaction** on iOS 17 and 18).
3. Tick the cards you pay with, choose **Run Immediately** and tap **Next**.
4. Tap **Create New Shortcut** or **New Blank Automation**.
5. Search for **Kerb** and add **Log Apple Pay payment**.
6. Tap **Amount**, then **Select Variable**, then **Shortcut Input**. Tap **Shortcut Input** again and pick **Amount**.
7. Do the same for **Merchant**, picking **Merchant**. Then tap the arrow to see **Card** and pick **Card or Pass**. Skip Card if you only pay with Monzo.
8. Tap **Done**.

Leave **Show When Run** on for the action: that's the message about your eating-out week.

If Kerb is closed when you pay, the payment is added the next time you open it. If Kerb is running, it's added straight away.

## If you can't find Kerb's action: a link

This opens Kerb each time you pay.

1. Add a **URL Encode** action for the payment's **Merchant**, one for its **Amount** and one for its **Card or Pass**. The payment is called **Shortcut Input**, or **Transaction** on iOS 27.
2. Add **Open URLs** and paste `kerb://applepay?merchant=[Merchant]&amount=[Amount]&card=[Card or Pass]`. Replace each part in brackets with the matching **URL Encoded Text**.

## Check it works

Pay for something small with Apple Pay, then open **Apple Pay auto-log** in Kerb: it shows the last payment logged. **Test it** on the same page only checks Kerb's side, with a £0.01 payment that it deletes again.

If nothing arrives, check in Shortcuts that the automation is on, that it covers the card you paid with, and that Amount and Merchant show those words rather than "Shortcut Input" or "Transaction".

## What gets logged

- The payment is saved as an expense with the merchant as its title and "Apple Pay · <card>" as its note. It goes into your Monzo account in Kerb if you've connected Monzo, otherwise your selected account.
- A payment with another bank's card doesn't go into the Monzo account. Kerb uses the account with that bank's name, otherwise your selected account (or another that isn't Monzo). If Monzo is your only account, Kerb creates one named after the card. Kerb tells cards apart by the name Shortcuts sends, so fill in the **Card** field.
- The category comes from what Kerb has learned for that merchant (if you re-categorise a payment, later ones from the same merchant follow your choice). Otherwise it's the category Monzo gave that merchant last time, or Eating out for a takeaway Kerb knows. Failing that it goes into Shopping, or your first expense category. You're never asked, so logging is instant. Change it later if it's wrong.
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
