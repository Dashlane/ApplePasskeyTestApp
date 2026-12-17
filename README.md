# Passkey Test

An iOS passkey provider for **testing how websites handle different passkey algorithms**.

Apple's built-in passkeys always use ES256 (P-256). With Passkey Test you pick any COSE algorithm, from classic ones like P-384, Ed25519 and RSA to post-quantum ML-DSA. Every passkey the app creates uses that algorithm, **whatever the website asks for**. You then see whether the site registers it, rejects it cleanly, or breaks.

<p align="center"><img src="PasskeyTestApp/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" width="128" alt="Passkey Test icon"></p>

> **Test tool only.** Don't use it for real accounts. Passkeys are stored in the Keychain, synced through iCloud Keychain unless you turn that off. Private keys are also encrypted with AES-256-GCM, using a master key in the Keychain, and are decrypted only to sign. That protects them at rest, but not as well as a hardware-bound authenticator.

## Try it without building

Join the TestFlight beta on your iPhone or iPad (iOS 17 or later):

**[testflight.apple.com/join/ngxjtc9Q](https://testflight.apple.com/join/ngxjtc9Q)**

<p><img src="docs/testflight-qr.png" width="180" alt="QR code for the TestFlight beta link"></p>

Scan the code with your phone's camera, or tap the link on the device. If TestFlight isn't installed, the link takes you to the App Store to get it first. Then turn on the provider as described in [step 5](#5-turn-on-the-provider) and see [Using it](#using-it). Remember it's a test tool: don't use it for real accounts.

---

## Requirements

- A Mac with **Xcode 16 or later**.
- An iPhone or iPad with **iOS 17 or later**, the first version that lets third-party apps provide passkeys. Use a real device: third-party passkey providers are unreliable in the Simulator.
- Or a Mac with **macOS 14 (Sonoma) or later**, using the Mac Catalyst build. See [Running on the Mac](#running-on-the-mac).
- An **Apple Developer account**. A paid membership is recommended. The app needs the *AutoFill Credential Provider* and *App Groups* capabilities, which free personal teams may not be able to use.

---

## Setup

### 1. Clone the repository

```sh
git clone https://github.com/<you>/<this-repo>.git
cd <this-repo>
```

### 2. Add your signing settings

Your team ID and bundle IDs live in a local file that git ignores, so they never get committed.

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

Edit `Config/Local.xcconfig`:

```
DEVELOPMENT_TEAM = ABCDE12345
BUNDLE_ID_PREFIX = com.yourname.passkeytest
```

- **`DEVELOPMENT_TEAM`** is your 10-character team ID. Find it in Xcode › Settings › Accounts (select your team), or at developer.apple.com › Account › Membership.
- **`BUNDLE_ID_PREFIX`** must be unique to you, for example `com.yourname.passkeytest`. Everything else is derived from it:

| | Value |
|---|---|
| App bundle ID | `com.yourname.passkeytest` |
| Extension bundle ID | `com.yourname.passkeytest.provider` |
| App Group | `group.com.yourname.passkeytest` |

These are the Release IDs, used when you archive (TestFlight, App Store). **Debug builds**, which is what ⌘R runs, add `.dev` to each one (`com.yourname.passkeytest.dev`, `group.com.yourname.passkeytest.dev`, and so on) and are named **Passkey Test Dev**. They're a separate app with their own passkeys, so a build from Xcode and the TestFlight build can be installed together, on a Mac or an iPhone, and each appears as its own passkey provider. Automatic signing registers the `.dev` IDs the first time you build.

> Don't change the team in Xcode's **Signing & Capabilities** tab. Xcode would write your team ID into the project file, which is committed. Set it only in `Config/Local.xcconfig`.

### 3. Open the project

```sh
open PasskeyTestApp.xcodeproj
```

Xcode downloads the one dependency, [OpenSSL-Package](https://github.com/krzyzanowskim/OpenSSL-Package). Wait for "Resolving Package Graph" to finish.

### 4. Build and run on your device

1. Connect the iPhone or iPad. If iOS asks, enable **Settings › Privacy & Security › Developer Mode** and restart the device.
2. In Xcode's toolbar, select the **PasskeyTestApp** scheme and your device.
3. Press **⌘R**.

With automatic signing, Xcode registers both bundle IDs and the App Group under your team the first time you build. If it reports a provisioning or App Group error, open **Signing & Capabilities** for each target, check that the App Group shows without errors, and build again. Use the refresh button next to App Groups if needed.

### 5. Turn on the provider

On the device, open **Settings › General › AutoFill & Passwords** and switch on **Passkey Test**. On iOS 18+, the app has an **Open AutoFill Settings** button that takes you there.

---

## Running on the Mac

The same app and extension run on macOS 14+ through **Mac Catalyst**. Every algorithm works there, including the OpenSSL ones. The setup is the same as above, with one Xcode difference:

1. In Xcode's toolbar, select the **PasskeyTestApp** scheme and **My Mac (Mac Catalyst)** as the destination, then press **⌘R**. Xcode registers your Mac as a development device the first time.
2. Turn on the provider in **System Settings › General › AutoFill & Passwords** (macOS 15+), or **System Settings › Passwords › Password Options** (macOS 14). Switch on **Passkey Test Dev** for the build from Xcode, or **Passkey Test** for the TestFlight build. Both can be on at once.
3. Create a passkey on a website in **Safari** and choose **Passkey Test**. Other browsers' support for third-party passkey providers on macOS varies.

Both targets share the passkeys and master keys through the *Keychain Sharing* group `<bundle ID>.shared`, set in the entitlements files. All provisioning profiles allow it, so it needs no setup. The Mac build uses the same group, so synced passkeys move between iOS and macOS.

### Syncing

Passkeys sync through iCloud Keychain between devices that are signed in to the same Apple Account, have iCloud Keychain switched on, and run builds signed by the same team. A passkey from another device shows up in the system's passkey sheet after you open Passkey Test once on that device. Deleting a synced passkey deletes it everywhere.

The Mac build uses its own entitlements files (`*-macOS.entitlements`), which add the App Sandbox that Mac apps require. It keeps the same bundle IDs and App Group as iOS. If signing fails on the App Group, open **Signing & Capabilities** with the Mac destination selected and let Xcode fix the provisioning.

---

## Using it

1. Open **Passkey Test** and pick an algorithm, for example *ES384 (-35)*.
2. In Safari, go to a site that supports passkeys, such as [webauthn.io](https://webauthn.io), and start creating a passkey.
3. When iOS asks where to save it, choose **Passkey Test**.
4. The confirmation screen shows the website, the algorithm being used, and the algorithms the site asked for. If the site didn't list your algorithm, it warns that it's forcing it. You can pick a different algorithm for this passkey on that screen: the algorithms the site asked for come first, in the site's order of preference, followed by all the others. Tap **Create**.
5. Sign in to test signature verification. After you pick Passkey Test in the system sheet, the app shows its own list of your passkeys for that site, with each one's algorithm and creation date. The one you picked in the sheet is marked *Chosen*. Tap the one to sign in with.

### Options

| Option | Where | What it does |
|---|---|---|
| Algorithm | App, main list | The algorithm for new passkeys. |
| Fall back to the RP's algorithms | App | Off (default): always use the selected algorithm. On: if the site doesn't list it, use the first algorithm the site lists that the app supports. |
| Sync with iCloud Keychain | App | On (default): new passkeys sync to your other iPhones, iPads and Macs through iCloud Keychain. Off: new passkeys stay on this device. Each saved passkey shows a cloud or device icon. |
| AAGUID | App | The AAGUID in new passkeys. Type one (with or without dashes), or use *Default*, *All zeros* or *Random*. Useful for testing a website's authenticator allow list. |
| Set UV flag | App | Whether registrations and sign-ins claim *user verified* (UV). On by default. |
| Accept conditional create | App | Off (default): decline websites' automatic passkey upgrades. On: accept every one, with no prompt. See [Conditional create](#conditional-create). |
| Set UP flag | App, under *Accept conditional create* | Whether passkeys made by conditional create claim *user present* (UP). Off by default. |
| Algorithm | Passkey-creation screen | Overrides the app's algorithm for that one passkey. The website's algorithms come first, in its order; any the app doesn't support are shown but can't be selected. Below them are the app's other algorithms, which the website didn't list, so you can test one it accepts without advertising it. |
| Set UV flag | Passkey-creation screen | Overrides the app setting for that one passkey. |
| Set UV flag | Sign-in passkey list | Overrides the app setting for that one sign-in. |

Saved passkeys appear at the bottom of the app. Tap one to open its website (`https://` + the RP ID) in your browser, or swipe to delete it. The list updates live: right away when the extension creates or changes a passkey (handy on the Mac, with the app next to Safari), and within a couple of seconds when a passkey arrives from another device through iCloud Keychain.

### Conditional create

On iOS 18 and macOS 15 or later, websites can ask for a passkey without a prompt: they call `navigator.credentials.create()` with `mediation: "conditional"`, usually right after a password sign-in. This is also called an automatic passkey upgrade. The system passes these requests to the provider, which can't show any UI and either creates the passkey or declines.

A real password manager only accepts if it has a saved password for that account that it filled recently. Passkey Test has no passwords, so the **Accept conditional create** switch decides on its own:

- **Off** (default): every request is declined, as when a password manager's conditions aren't met.
- **On**: every request creates a passkey with your selected algorithm, AAGUID and UV setting, unless that user already has a passkey for the site in Passkey Test. **Set UP flag** is off by default, so the passkey has UP = 0, which WebAuthn allows only for conditional create.

These passkeys are labelled *Created by conditional create* in the app, and each request is written to the logs.

> **Not yet confirmed:** iOS may check by itself that the provider just filled a password for that account before calling it. If it does, a provider that only serves passkeys never receives these requests. The logs show `performWithoutUserInteractionIfPossible(passkeyRegistration:)` when one arrives.

### WebAuthn Signals API

On iOS 26 and macOS 26 or later, the provider receives the website's [Signals API](https://w3c.github.io/webauthn/#sctn-signal-methods) calls. Every signal is written to the logs with its full contents.

| Website calls | What Passkey Test does |
|---|---|
| `PublicKeyCredential.signalUnknownCredential()` | Marks that passkey as deleted by the website. |
| `PublicKeyCredential.signalAllAcceptedCredentials()` | Marks the user's passkeys that aren't in the list as deleted, and restores marked ones that are in it again. |
| `PublicKeyCredential.signalCurrentUserDetails()` | Renames the user on that user's passkeys. |

Passkeys are never actually deleted by a signal. A marked passkey is no longer offered in the system's passkey sheets, but it stays in the app, shown in red with the date and the signal. It also stays in the sign-in passkey list, so you can check how the website handles it. To undo a mark, swipe right on the passkey in the app and tap **Restore**, or long-press it.

---

## Algorithms

| Algorithm | COSE ID | Details | Implementation |
|---|---|---|---|
| ES256 / ESP256 | -7 / -9 | ECDSA P-256 + SHA-256 | CryptoKit |
| ES384 / ESP384 | -35 / -51 | ECDSA P-384 + SHA-384 | CryptoKit |
| ES512 / ESP512 | -36 / -52 | ECDSA P-521 + SHA-512 | CryptoKit |
| ES256K | -47 | ECDSA secp256k1 + SHA-256 | OpenSSL |
| EdDSA / Ed25519 | -8 / -19 | Ed25519 | CryptoKit |
| Ed448 | -53 | Ed448 | OpenSSL |
| RS256 / RS384 / RS512 | -257 / -258 / -259 | RSA-2048 PKCS#1 v1.5 | Security framework |
| PS256 / PS384 / PS512 | -37 / -38 / -39 | RSA-2048 PSS | Security framework |
| RS1 | -65535 | RSA-2048 PKCS#1 v1.5 + SHA-1 (deprecated, for testing rejection) | Security framework |
| ML-DSA-44 / 65 / 87 | -48 / -49 / -50 | Post-quantum, FIPS 204 | OpenSSL |

ESP256, ESP384 and ESP512 are the newer "fully specified" COSE identifiers for the same curves.

### What the app returns

- **Attestation:** format `none`.
- **AAGUID:** `9356e375-8492-4203-80d8-923ee6de54d4` by default. You can change it in the app.
- **Flags:** UP, BE and BS are always set; UV depends on the switch.
- **Signature counter:** always 0.
- **COSE public keys:**
  - EC2 (kty 2) for ECDSA: crv 1, 2 or 3 for the P-curves, crv 8 for secp256k1.
  - OKP (kty 1) for EdDSA: crv 6 for Ed25519, crv 7 for Ed448.
  - RSA (kty 3).
  - AKP (kty 7, `pub` at label -1) for ML-DSA, as defined in draft-ietf-cose-dilithium.

Expect many websites to reject ES256K, Ed448, RS1 and ML-DSA. That's what this tool is for.

---

## Troubleshooting with logs

The app and its extension write every step to a shared log: the request iOS passed in, the chosen algorithm, the generated key, the returned data, and any errors.

- **On the device:** open the app › **Logs**. You can copy, share or clear the log there.
- **Mac Catalyst build:** the log is also a file on your Mac, at `~/Library/Group Containers/<App Group>/Library/log.txt`.

If Safari says the operation was cancelled and the log has no `[ext]` lines, the extension never started. Check that the provider is enabled in Settings and that both targets were signed with the same App Group.

---

## Project layout

```
Config/            Base.xcconfig (committed) + Local.xcconfig (yours, git-ignored)
PasskeyTestApp/    The app: algorithm picker, settings, saved passkeys, log viewer, icon
PasskeyProvider/   The credential provider extension: passkey creation and sign-in
Shared/            Code used by both: algorithms, CBOR/COSE, crypto, WebAuthn data, storage, settings, logging
docs/              testflight-qr.png (QR code for the TestFlight link)
ci_scripts/        Xcode Cloud: ci_post_clone.sh creates Config/Local.xcconfig from the workflow's team and bundle ID
                   ci_post_xcodebuild.sh writes each TestFlight build's What to Test notes and tags it testflight/<build>
```

---

## License

Copyright 2026 Dashlane SAS

Licensed under the [Apache License, Version 2.0](LICENSE). You may not use this project except in compliance with the License. Unless required by applicable law or agreed to in writing, it is distributed on an "AS IS" basis, without warranties or conditions of any kind.

The [OpenSSL-Package](https://github.com/krzyzanowskim/OpenSSL-Package) dependency is distributed under its own license.
