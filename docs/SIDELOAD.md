# Installing Kerb on an iPhone from a Windows PC

Kerb is not on the App Store. Each push to `main` builds an **unsigned** IPA that you sign with your own Apple ID and install yourself ("sideloading"). This guide covers two Windows tools: **Sideloadly** (simplest) and **AltStore** (can refresh the app over Wi-Fi on its own). Choose one and stick with it (see [Pick one tool](#pick-one-tool-and-stick-with-it)).

## 1. Download the IPA

Open the [Releases page](https://github.com/OmarM-Devv/kerb/releases/latest) and download `Kerb-unsigned.ipa`. The newest build is always at:

<https://github.com/OmarM-Devv/kerb/releases/latest/download/Kerb-unsigned.ipa>

- For **Sideloadly**, download it to the PC.
- For **AltStore**, download it on the iPhone in Safari, then save it to the Files app.

## 2. Prerequisites (both methods)

1. Install **iTunes** and **iCloud** using the installers from Apple's website, **not** the Microsoft Store versions. Sideloadly and AltServer need the libraries from Apple's standalone installers; the Store versions do not work.
   - iTunes: <https://www.apple.com/itunes/> (choose the Windows download from Apple, not the Microsoft Store link)
   - iCloud for Windows: download it from Apple's support site
   - If you already have the Microsoft Store versions, uninstall them first.
2. Use a USB cable to connect the iPhone to the PC. Unlock the phone and tap **Trust** when it asks "Trust This Computer?", then enter your passcode. Open iTunes once to check that it can see the phone.
3. Use an Apple ID that you're happy to sign apps with. A free Apple ID works (limits are below). You can make a separate Apple ID just for sideloading if you'd like to keep your main one out of it.

## 3a. Install with Sideloadly

1. Download Sideloadly for Windows from <https://sideloadly.io> and install it.
2. Open Sideloadly with the iPhone plugged in and unlocked. Check that your phone shows in the **iDevice** list.
3. Drag `Kerb-unsigned.ipa` onto the Sideloadly window (or click the IPA icon and select it).
4. Enter your **Apple ID** email and click **Start**. Then enter your Apple ID password, and the two-factor code if asked. Sideloadly sends these to Apple only, to create the signing certificate.
5. Wait for "Done". Kerb now appears on the home screen.
6. Do the one-time setup on the phone (section 4).

**To re-sign every 7 days:** plug the phone in, open Sideloadly and install the same (or a newer) IPA again with the same Apple ID. Recent versions of Sideloadly can also refresh automatically in the background while the PC is on. If you rely on that, check Sideloadly's own documentation for the current setting.

## 3b. Install with AltStore

AltStore has two parts: **AltServer**, which runs on the PC, and the **AltStore** app on the phone. Once they're set up, AltStore can refresh Kerb over Wi-Fi without a cable.

1. Download **AltServer for Windows** from <https://altstore.io> and install it. Run it; it sits in the system tray (bottom-right, maybe under the `^` arrow).
2. With the phone plugged in and unlocked, click the AltServer tray icon, then **Install AltStore**, then your iPhone. Enter your Apple ID and password when asked.
3. On the phone, do the one-time setup in section 4 (trust the developer profile, enable Developer Mode) so that AltStore can open.
4. Save `Kerb-unsigned.ipa` to the Files app on the phone (download it from the Releases page in Safari).
5. Open **AltStore** and go to the **My Apps** tab. Tap **+** at the top-left and select `Kerb-unsigned.ipa` in Files. AltStore signs and installs it. Leave AltServer running on the PC while you do this.

**Automatic refresh over Wi-Fi:**

- In iTunes, select the phone and open **Summary**. Tick **Sync with this iPhone over Wi-Fi**, then click **Apply**. You only need to do this once, over USB.
- Keep AltServer running on the PC (it can start with Windows), with the PC and phone on the **same Wi-Fi network**.
- AltStore then refreshes Kerb (and itself) in the background when they near expiry. You can also open AltStore and tap **Refresh All** in My Apps.

Note: AltStore counts as one of your sideloaded apps (see the limits below).

## 4. One-time setup on the iPhone

Do these steps once, after the first install with either tool:

1. **Enable Developer Mode (iOS 16 and later):** go to **Settings > Privacy & Security > Developer Mode** and switch it on. The phone restarts. After it restarts, tap **Turn On** and enter your passcode. The Developer Mode option only shows up after you've tried to install a sideloaded app.
2. **Trust the developer profile:** go to **Settings > General > VPN & Device Management**. Under "Developer App", tap your Apple ID, then **Trust "your Apple ID"** and **Trust** again. The phone needs an internet connection for this.
3. Open Kerb.

If you skip these steps, you'll see "Untrusted Developer" or "Developer Mode required" when you open the app.

## Free Apple ID limits

Apple limits apps signed with a free Apple ID:

- **Apps expire after 7 days.** After that, Kerb won't open until you re-sign it: reinstall with Sideloadly, or refresh in AltStore. Your data stays on the phone while the app is expired and is still there after re-signing, **as long as the bundle ID stays the same and you don't delete the app**.
- **Maximum 3 sideloaded apps** active at once per device. AltStore uses one of these slots.
- **Maximum 10 App IDs per 7 days.** Each new app (and some tools' helper extensions) registers an App ID. If you hit the limit, wait for older IDs to expire. Re-signing the same app doesn't use new IDs.

With a **paid Apple Developer Program** membership (US$99 a year, local prices vary), signed apps last **1 year** instead of 7 days, and the 3-app and 10-ID limits don't apply. Sideloadly and AltStore both work with a paid account.

## Updating Kerb

**With FlareStore:** add this source once, and each new release then shows up as an update:

`https://raw.githubusercontent.com/OmarM-Devv/kerb/feed/source.json`

**By hand:** download the newer `Kerb-unsigned.ipa` and install it **over the top** of the existing app, with the same tool and the same Apple ID. Don't delete the old app first. Installing over the top keeps all your data, because the bundle ID stays the same. Installing a new build also resets the 7-day clock.

### Pick one tool and stick with it

AltStore changes the bundle ID when it signs an app (it adds your team ID). Sideloadly normally keeps the original `dev.omarm.kerb`. If you install with one tool and later with the other, iOS may treat them as **two different apps**, and the second one starts with no data. The same applies if you change Apple ID. Choose Sideloadly or AltStore, and keep using it with the same Apple ID.

## Your data: back it up before deleting the app

Kerb keeps your data **only on the phone**: transactions, budgets and settings are in the app's local database. Monzo connection secrets are in the iOS **Keychain**. Kerb has no cloud sync of its own.

**Deleting the app deletes your data.** Re-signing or updating doesn't. Before you delete Kerb, switch tools or Apple ID, or reset the phone, make a backup with Cashew's built-in backup/export:

- **Settings > Backups > Export Cashew Data File** saves a full backup file: transactions, budgets, settings and Kerb's own data (payday, caps, bills, goals and the record of which Monzo payments are already in the app). Save it to Files or iCloud Drive. Restore it later with **Settings > Backups > Import Cashew Data File**.
- **Settings > Import & Export > Export CSV File** gives a spreadsheet of transactions. Use it as a readable copy; it's not a full backup.

Then close Kerb fully and open it again. The backup only replaces your data when the app starts, so nothing you enter before then is kept, and Kerb doesn't sync until then.

Your Monzo client secret and login are never in a backup. After restoring onto a fresh install you may need to connect Monzo again (see [MONZO-SETUP.md](MONZO-SETUP.md)), because Keychain items are tied to the signing identity.

What to expect when Monzo syncs after a restore:

- Payments already in the backup aren't added twice. Payments made since the backup are imported again, back to about 90 days. For older ones, use **Re-import full history** on the Monzo sync screen.
- If Kerb isn't sure whether a payment is already there, or you may have deleted it, it doesn't add a second one. It lists the payment under **Settings > Kerb > Monzo sync** as **Check this payment**.
- **Backups made before this version** don't include Kerb's own data. They still restore, but on a fresh install you have to set up payday, caps, bills and goals again. The next sync compares the last 90 days with Monzo: if an amount differs, Kerb uses Monzo's (unless you changed it after the payment settled) and asks you to check. Make a new backup after updating.

## Troubleshooting

- **Sideloadly/AltServer can't see the phone:** make sure iTunes and iCloud are Apple's website versions, the phone is unlocked and trusted, and iTunes can see it. Try another cable or USB port.
- **"Maximum number of apps" error:** you already have 3 sideloaded apps. Remove one you don't need (but not Kerb, unless you've backed it up).
- **App won't open after a week:** it has expired. Re-sign it (Sideloadly reinstall or AltStore refresh); your data is still there.
- **AltStore won't refresh over Wi-Fi:** check AltServer is running, both devices are on the same network, and "Sync with this iPhone over Wi-Fi" is on in iTunes. Plug in over USB once and refresh to recover.
