# Handoff: create provisioning profiles inside Freeside with the user's Apple ID

> **Current handoff — 1 January 2027 (Freeside 1.0.2 build 16 — released, replaces build 15)**
>
> **Branch and release state**
> - Freeside 1.0.2 build 16 is published on public `main`, tag `v1.0.2`, and the GitHub Release **Freeside 1.0.2** (asset replaced in place; build 15 is superseded). Keeping version `1.0.2` means installed 1.0.2 users do not get another update prompt.
> - Version is `1.0.2` build `16` (`MARKETING_VERSION = 1.0.2`, `CURRENT_PROJECT_VERSION = 16`). Keep only the unsigned `Freeside.ipa` asset (no sha256 asset), with no signing assets or personal identifiers inside.
>
> **Implemented on this branch**
> - **Apple ID sign-in fix for January 2027:** uses serial `C02000010000`, migrates a saved identity from the old serial and re-provisions once, sends the current macOS client identity (`MacBookPro17,1`, `Mac OS X;27.2.1;26B131`, `com.apple.akd/1.0`, `akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0`), `X-Xcode-Version: 27.0 (27A5218g)` and `capp: Xcode` in `cpd`. User confirmed sign-in works with the new headers on device.
> - **One certificate sheet on Signing and Account:** `CertificateSheet` and `CertificateCard` replace the old create/import pop-ups. **Create with Apple ID**, **Add a file** and **Your certificate** all stay on one sheet with the file picker on top, so no pop-up waits for another one.
> - **Create certificate with Apple ID:** `AppleAccount.makeCertificate` makes the key and CSR on the iPhone, `DeveloperPortal.add` submits it and polls for the certificate by public key, and `SigningCertificate.join` saves `Documents/signing.p12` plus `signing_p12_password` using the pure Swift `PKCS12` writer (`Freeside/AppleID/PKCS12.swift`). The sheet shows the password with **Copy** and **Save a copy** (system file exporter). If Apple has no room (`3250` limit / `7460`), the sheet lists the certificates on the account and only revokes the one the user chooses via `DeveloperPortal.revoke`. Never revokes by itself.
> - **Adding a certificate is checked first:** `.p12` or PEM certificate + key (together or one after another) are read by content in `CertificateFile`; password, key match and expiry are checked with `SigningCertificate.open` / `belongs` / `hasExpired` before `SigningIdentityImport.saveP12` replaces anything. A failed save restores the old `.p12` and password. A `.p12` that does not open shows **Add it again** in Signing.
> - **Profiles follow the certificate:** `SigningProfiles.refresh` drops picked/bundled profiles that do not contain the current certificate, so a profile made for an old certificate is not reused after creating a new one. The old OpenSSL export bridge (`CertificateP12.m`, `CertificateExport.swift`, `CertificateCreation.swift`) was removed.
> - **Build 4–7 fixes:** install progress is monotonic and resets the engine stage per install; library data, downloaded IPAs and moved Documents paths survive panic/reboot; the default profile fallback stays on Freeside's/imported profile instead of the newest Apple-ID profile; turning on **Use profile App ID** auto-selects an existing Apple ID App ID and fetches its profile without the intro flow; changing an installed app's Bundle ID offers **Update current one** or **Install a second one** with data preservation.
> - **Build 8 free-profile limit fix:** before each install, `ds_ipa_install_path` escapes the sandbox and hides free-profile markers from enough sideloaded bundles to leave at most two distinct identifiers, restoring them afterwards. `removexattr` on another app requires temporarily changing its APFS fsnode owner to mobile, mode to `0755`, and clearing blocking `bsd_flags`/`internal_flags`/`ino_flags_ext` (`apfs_get_meta`/`apfs_set_meta` in `pe/apfs.m`), with a sandbox path-token fallback. A failed app no longer stops the loop. `ds_free_bypass` still lowers the cached tracker `used` count to 2 when the cache exists.
> - **Build 16 fix (in 1.0.2 replacement):** diagnosed the 13 Pro failure after build 15 installed an app: the second app `Clip.ipa` from the AltStore source was actually an HTML Patreon “no permission” page (161,780 bytes), not a ZIP. `zsign` returned `unzip failed`, the engine returned code `-20`, and the UI wrongly claimed the build had no certificate. Now `DeviceService.downloadIPA` checks HTTP status and validates the ZIP local header + end record, `DeviceService.install` and `InstallView.resolveIPAPath` reject invalid local files, and `Problem` shows the clear damaged/incomplete/not-an-IPA message. The engine propagates the real signer error (`gNPLastSignError`) and returns `-21` for signing/file failures; `-20` is reserved for genuinely missing profile/identity.
> - **Build 14–15 fixes (unpublished):** certificate creation now shows a visible fourth progress step **Refreshing Freeside's profile**, and the certificate sheet intro explains in plain words that Freeside refreshes its own profile for the new certificate so all apps still use one profile. It also warns that if SideStore, AltStore, Zeus, iLoader or another sideloader uses a different certificate, apps it signed can stop opening or updating until signed again. The Signing page now says Freeside uses one profile for every app and that another is only needed for a separate App ID. Screenshots for review: `/Users/enzo/Desktop/freeside-certificate-warning.png`, `/Users/enzo/Desktop/freeside-certificate-refreshing.png`, `/Users/enzo/Desktop/freeside-certificate-ready.png`, `/Users/enzo/Desktop/freeside-one-profile-creating.png`.
> - **Build 13 fixes (unpublished):** keeps the default setup at one profile: Freeside's own embedded App ID is the fallback for every app (the exploit), with **Use profile App ID** still off unless the user wants another profile/App ID. After creating a new certificate (which no longer matches the profile Freeside was installed with), `AppleAccount.makeCertificate` now automatically renews the profile for Freeside's own App ID with the new certificate, so no profile per app is needed and no new App ID is consumed. When there is no usable profile at all, the install flow asks for/creates that one Freeside profile (or lets the user sign in or add a matching profile file), never an app-specific profile for a plain install. A no-account install still uses the matching embedded profile normally. Build 12's icon fix remains.
> - **Build 12 fixes (unpublished):** the default profile fallback now requires the embedded/picked profile to contain the current signing certificate. Before, `SigningProfiles.refresh` filtered imported profiles by certificate but kept Freeside's own embedded profile even when the user had created a new certificate; signing with that pair made iOS reject every install without its own profile (Duolingo/Twitch/WorkGlass, even Freeside itself under the matching App ID) with `0xe8008015`, while apps with a profile made for the current certificate still installed. Now any valid profile made for the current certificate is reused as the fallback for every app, and when none matches, the app asks for one profile before installing. Extracted IPA icons now use a stable `freeside-icon:<name>` reference instead of an absolute path tied to an old app-container UUID, are migrated on launch, and are re-extracted from the kept IPA if the file is gone, fixing missing icons in **Not installed** after an app update/restart. The `0xe8008015` message now explains certificate mismatch first.
> - **Build 11 fixes:** the install engine re-applies the `amfid` app-ID data bypass (retargeting `application-identifier` to `keychain-access-groups`) immediately before every install, after signing. If iOS restarts `amfid` after Device Access started, the in-memory bypass was lost and apps installed without their own profile failed with `0xe8008015`; now signing with the active explicit Freeside/default profile works for any bundle ID again without creating a profile per app.
> - **Build 10 fixes:** the App page no longer gives the misleading “Install it again and Freeside will use the profile for this app” hint; when the Bundle ID and Signed App ID differ it now explains the exact cause and offers **Use profile App ID and update** (data-preserving replace under the profile App ID). The GitHub update check now presents its sheet from the main view and retries when the app becomes active after an offline launch.
> - **Build 9 fixes:** long-running Device Access sessions no longer fail new installs with code `-30` when `installd` has restarted — process lookup retries with checked name reads and falls back to the kernel PID hash table if the `allproc` walk misses the daemon. The certificate password also supports long-press **Copy Password** (in addition to the Copy button) from `CertificateSheet`.
> - Sign-in keeps the January 2027 serial/header fix; `DeveloperPortal` kept the working 2027 headers and only gained the certificate changes (`machine`, `isFull`, `revoke`, empty DELETE response). README, DESIGN and RESEARCH are updated for 1.0.1.
>
> **Device and testing state**
> - The iPhone 13 Pro is on Freeside 1.0.1 build 11 (log header `Freeside 1.0.1 (11)`). Its build 11 log shows the fallback embedded profile UUID changed to `64ccd166-…` after the app was reinstalled, while installs with a matching SoundCloud profile and its current certificate succeeded; apps without their own profile (Duolingo, Twitch, WorkGlass) and even a Freeside reinstall under the matching profile failed with `0xe8008015` because the embedded fallback profile did not contain the current signing certificate. Build 11's `amfid` bypass was active (`[ipa] aidp apply=0`) in the same log, confirming the failure was the profile/certificate pair, not the app-id bypass. The 13 Pro has Freeside, SoundCloud, Spotify, Zeus and zContainer installed, which reproduced the four-app free-profile limit failure in build 7: `freehide` could only remove Freeside's marker and failed with `EPERM` on Zeus; build 8 addresses that.
> - Published 1.0.2 build 16 asset on the developer Mac Desktop: `Freeside-1.0.2-build16.ipa` (SHA-256 `c3093fb812e9788c80be85e8f5fbdef85de5da4ae80b14659515ba61ebd533de`). Superseded 1.0.2 build 15 was `Freeside-1.0.2-build15.ipa` (SHA-256 `cb894ae137bdbed3a9e4ffbc19da2158befdff8feb470a9628e73b9482e0caf8`). Published 1.0.1 build 11 remains at `17242ba93c9090ff5528e34ddd2d10e5adf77e3cacf20b6443f69475c24fcb53`; builds 12–14 were unpublished test builds. Do not commit IPAs or signing assets. Earlier test IPAs include `Freeside-1.0.1-build10.ipa` (`c57f9ef9…`), `Freeside-1.0.1-build9.ipa` (`93278ca8…`), `Freeside-1.0.1-build8.ipa` (`3295cde1…`), `Freeside-1.0.1-build7.ipa` (`0d46a292…`) and `Freeside-1.0.1-build3.ipa` (`25ac9006…`).
> - The iPhone 15 Pro Max (`iPhone16,2`, iOS 27.0.1 24A446) is on the newest released 1.0.1 and installs work. After ~9 hours of Device Access running, its install log showed `[mient] installd not found` and install failed immediately with code `-30` even though `installd` had restarted as a new PID. Build 9 adds the PID-hash and checked-read process lookup fallback described above; verify a Spotify install on that device after updating it.
> - `devicectl device info apps` may not list Freeside on the 13 Pro; `ideviceinstaller -u <udid> list` does. Device logs are read with `afcclient -u <udid> --container <freeside-bundle-id> get /Documents/freeside.log <dst>`.
> - Direct local signing with the user's exported certificate currently has no matching `.mobileprovision` for the installed Freeside App ID containing the new certificate, so iLoader was left untouched and the stored iLoader key was restored. Do not press **Continue** on iLoader's “Maximum certificates reached” dialog; it can replace the current certificate.
>
> **Follow-up testing**
> - Install build 9 on the 13 Pro, then repeat the SoundCloud install with **Use profile App ID** and confirm it succeeds with four/five sideloaded apps installed. Check `Documents/freeside.log` for `freehide` lines showing other bundles hidden, e.g. `removexattr ... rc=0`.
> - Install build 9 on the 15 Pro Max (over 1.0.0) and confirm installing Spotify no longer fails fast with code `-30`; check that `[mient] installd pid=...` appears and the install proceeds.
> - On the certificate sheet, long-press the password and confirm the **Copy Password** menu appears and copies it.
> - Test **Update current one** and **Install a second one** when changing Bundle ID on an installed app.
> - Test that **Use profile App ID** selects an existing Apple ID App ID without the intro flow, and that the default profile fallback still uses Freeside's/imported profile.
> - Sign in with a free Apple ID inside Freeside 1.0.1, tap **Create certificate**, confirm the certificate becomes Added, then create a profile and install an app with it.
> - Export the newly created certificate from **Account**, re-import it with its password, and confirm it validates.
> - Check error paths: wrong/expired code, certificate limit, offline, missing profile fallback.
> - Install build 13 on the 13 Pro. With no profile matching the current certificate, tap Install on WorkGlass/Duolingo: the flow should create/refresh the single **Freeside** profile (its own App ID) and then install; after that every other app should reuse that one profile with Use profile App ID off and no new profile per app. Confirm the installed app's Signed App ID is the Freeside profile App ID and the install log shows `[ipa] aidp apply=0` plus MI `ok=1`. If you create another new certificate with Apple ID, confirm the Freeside profile is refreshed automatically; with no Apple ID signed in, adding/importing a profile that matches the current certificate should also be reused as the default fallback.
>
> **Existing open checks**
> - Pairing has been tested against the Python stand-in and in the simulator, not yet through the real iPhone Settings pairing flow.
> - Respring still needs device confirmation.
> - Clear-all data clears files and login credentials; final verification for apps that restore credentials from backups is still pending.


## The problem in plain words

Freeside can already sign apps, keep several provisioning profiles, and automatically match an app to the profile whose App ID belongs to it. What it cannot do yet is **create a new provisioning profile when no matching profile exists**.

Today a user who installs Spotify with the Spotify profile gets a working Spotify. Then they install Geometry and see:

- Bundle ID: `com.robtop.geometryjump`
- Signed as: `com.spotify.client...` (Spotify's profile App ID)

The **Use profile App ID** toggle only works when the profile belongs to that app. A user who does not already know how to make an Apple provisioning profile is stuck, and sending them to Zeus, SideStore, AltStore or Xcode is confusing.

The goal: let Freeside sign in to the user's Apple account on-device, create/find the App ID and provisioning profile for an app's Bundle ID, save it in `Documents/SigningProfiles`, and automatically use it.

## Status (historical port notes)

The design prototype's round 31 Apple ID code has been ported into the real app under `Freeside/AppleID/`:
real SRP sign-in, 2FA, Anisette server rotation (jkcoxson first), teams, certificates, devices, App IDs, profiles and Keychain storage.
`SigningProfiles.shared` / `SigningProfileCatalog` refresh from `Documents/SigningProfiles`, match profiles to apps and pass the matched
profile path to the engine per install. `Use profile App ID` remains off by default and installing without it needs no account or App ID.

Remaining checks:

- Real Apple ID sign-in and **Create profile** need a test with a real account (the assistant does not have credentials). Apple profile creation
  needs this iPhone's UDID; on iOS 27 `MGCopyAnswer("UniqueDeviceID")` returns nil, so Freeside reads a pairing file in Documents or a
  single-device embedded profile. Put a pairing file in Freeside's folder if profile creation ends with `unknownIPhone`.
- The UDID is only needed for creating a new profile, never for installing with an existing/imported profile or with `Use profile App ID` off.
- Pairing is now implemented (round 34). On iOS 27 Freeside creates the pairing file itself: Apple ID sign-in and 2FA first, then if the
  phone is unknown `PairingSteps` shows Developer Mode steps; the user taps **Pair with Freeside** in Settings and types the six-digit code
  shown in Freeside. `PairingHost`/`PairingTalk`/`PairingCode` save `Documents/pairingFile.plist` with the UDID and profile creation continues
  automatically. Account → This iPhone → Pairing file shows whether the phone is known, lets you make a new one or remove it, and older
  pairing files in Documents still count for the UDID. Below iOS 27 only picking an existing pairing file is offered. This has been tested
  against the Python stand-in and in the simulator; it has not been tried with a real iPhone in Settings yet.
- App updates across signing identities (round 34/35): `TakenID` offers **Update <app>** (real engine backs up the data container and old
  app, replaces the old copy, reinstalls and restores data, rolling back on failure) and **Keep both** (`<bundle>.2`). `Problem.takenID`
  handles the case where the engine discovers the conflict during install. The design's “starts fresh” wording is intentionally changed
  in the real app to keeping the app's data.
- Respring still needs device confirmation after the lara-f2 WebKit respring implementation.
- When an app with the same Bundle ID was signed with another identity, Freeside now keeps its data: it backs up Documents/Library and the
  old app, uninstalls, installs the new signed copy, restores the data into the new container, and rolls back if that fails. Verified with a
  test app; `docs/RESEARCH.md` records the boundary and method.

## Current state (already implemented)

Do not redo these; build on them.

- Multi-profile storage and matching:
  - `Freeside/App/SigningProfiles.swift`
    - `SigningProfile` (parsed metadata: name, appID, teamID, uuid, wildcard)
    - `SigningProfileCatalog` stores profiles from `Documents/SigningProfiles`, `Documents/signing.mobileprovision`, and the bundle profiles.
    - `SigningProfileCatalog.profile(for:)` chooses exact Bundle ID match, then free-team suffix match (`bundle.TEAMID`), then wildcard, otherwise nil.
    - `SigningProfileCatalog.add(_:info:)` saves another profile and keeps the old active profile in `SigningProfiles`.
    - `SigningProfileCatalog.validate(_:)` validates profile bytes using the engine parser.
    - Catalog is refreshed on `Notification.Name.signingIdentityChanged`.
  - Engine helpers in `Freeside/Engine/kexploit/nonce_probe.m` and `Freeside/Engine/Freeside-Bridging-Header.h`:
    - `ds_profile_info_json(const char *path)` returns JSON metadata for one profile.
    - `ds_set_signing_profile_path(const char *path)` selects a profile for one install.
  - `Freeside/App/DeviceService.swift`
    - `install(path:options:profilePath:progress:)` passes the matched profile path to the engine and clears it afterwards.
  - `Freeside/Screens/InstallView.swift`
    - `run` and `updateAll` pass `SigningProfileCatalog.profile(for: source.bundle) ?? ...` to `DeviceService.install`.
  - `Freeside/App/SampleData.swift`
    - `AppItem.shownBundle` uses the matched profile's App ID when Use profile App ID is on.
  - `Freeside/Screens/OptionsPage.swift`
    - Uses `SigningProfileCatalog.profile(for: app.bundle)` for the profile ID, warnings, and info sheets.
    - **Use profile App ID is off by default.**
    - Toggle is under **Install options → Identity**.
  - `Freeside/Screens/SigningIdentityPage.swift`
    - Profile import stores a copy in `Documents/SigningProfiles` and sets the active profile.
    - Shows saved profiles when there is more than one.
- Signing certificate import already exists:
  - `.p12` + password or PEM cert/key under Settings → Signing → Certificate.
  - SideStore/AltStore certificate callback via `freeside://certificate?...`.
  - Certificate and profile status, password validation, and wrong-password problems are already handled.
- Engine signing:
  - `zsign` embeds the selected profile, signs all nested bundles/extensions, and installs via `MobileInstallation`.
- App build:
  - `bash scripts/build_unsigned_ipa.sh` writes `build/Freeside.ipa`.
  - Final unsigned IPA must remain version `1.0.2` build `16`, bundle `com.freeside.app`, no signing assets in the IPA.

## What to add

### 1. In-app Apple account sign-in

Add a real Apple account connection in Freeside. Reference implementations to study (respect their licenses and attribute):

- SideStore / AltStore Apple ID login and profile creation code.
- Anisette data generation/use for Apple's developer authentication.

Minimum requirements:

- UI under **Settings → Signing** (an **Apple Account** row/card):
  - Sign in with Apple ID and password.
  - Handle Apple's two-factor authentication (6-digit code) with a retry path and clear errors.
  - Store only what is needed in Keychain (session tokens / auth data). Never store the raw password long-term.
  - Show team name / team ID once signed in.
  - Sign out clears tokens and Keychain items.
  - Do not log passwords, 2FA codes, session cookies, auth headers, certificates, or private keys. Never print them to `freeside.log` or the UI.
- Network access is allowed only for Apple developer authentication/profile endpoints. Explain in the UI that Freeside contacts Apple to create the profile.
- Handle no network, Apple outage, wrong password, wrong/expired 2FA code, locked account, rate limits, and missing developer team membership in plain language.
- If anisette needs a server, make it configurable/transparent and do not hardcode secrets. Prefer on-device generation where practical. Document exactly what is sent to Apple or any anisette service.

### 2. Create a profile for an app

When the user opens an app's Install options, turns **Use profile App ID** on, and no matching profile exists:

- Show a clear call to action:
  - **Create profile for `<App name>`** or **Create profile for `<bundle id>`**.
- Tapping it:
  1. Requires an Apple account connection and an imported signing certificate.
  2. Uses the existing imported development certificate (match it in the Apple account) or, if none matches, guides the user to import/create the certificate. MVP may require the certificate to already be imported; do not silently generate a new identity unless explicitly handled and tested.
  3. Finds or creates the App ID for the app's Bundle ID.
     - Free personal teams may suffix the App ID with the team ID (for example `com.robtop.geometryjump.B5QZ74R3A9`). Freeside already treats `bundle.TEAMID` as matching via `InstallOptions.profileMatches` and `SigningProfile.matches`.
  4. Registers the device UDID if needed.
  5. Creates the iOS development provisioning profile with that App ID, the certificate and the device.
  6. Downloads the profile bytes, validates them with `SigningProfileCatalog.validate`, and saves them with `SigningProfileCatalog.add` (or equivalent atomic write into `Documents/SigningProfiles`).
  7. Refreshes `SigningProfileCatalog`, posts `.signingIdentityChanged`, and returns to the install options sheet.
- After creation, the matching profile must be selected automatically. Toggling **Use profile App ID** on must make Bundle ID and Signed as the app's matching App ID, not Spotify's.
- Also allow profile creation from Settings → Signing when a bundle ID is known, but the primary flow is from the app's Install options.
- Show profile limits clearly. On a **free Personal Team**, Apple allows **10 new App IDs per rolling 7 days**. The limit is on creating App IDs, not on making another profile for an App ID that already exists. Deleting an App ID does not give the slot back; recreating it still counts. Paid accounts use different limits.
- One tap creates **one App ID at most** (only when that app does not already have one) and **one profile** for that app. Do not batch-create IDs or profiles. Reuse an existing App ID/profile whenever possible so the action uses 0 new weekly slots. If Apple refuses because the limit is reached, show a plain-language message with when to try again; do not retry in a loop. Never fake a profile by modifying an existing profile. Apple's CMS signature must remain valid.

### 3. No matching profile fallback

If the user has no matching profile and chooses not to create one:

- Keep the current warning that the active profile belongs to another app.
- Do not silently use another app's profile while claiming Use profile App ID will work.
- Explain the path: **Create profile for this app** or **Import a profile**.

## UI/UX rules

Follow `DESIGN.md`:

- No gray dead ends. A missing profile offers **Create profile for `<app>`**.
- Plain language, no technical errors on screen; technical details only in the log.
- Apple sign-in and 2FA use `Freeside`'s own sheets/pop-ups, consistent with the existing design system.
- Progress while creating a profile uses `RunView` / `RunPlan` with real steps:
  - Checking Apple account
  - Checking App ID
  - Registering this iPhone
  - Creating profile
  - Saving profile
- The sheet continues into Install options or install after success.
- Never put Apple password, 2FA code, session token or signing secrets in logs, analytics, screenshots, docs or the repository.

## Files to inspect first

- `Freeside/App/SigningProfiles.swift`
- `Freeside/Screens/SigningIdentityPage.swift`
- `Freeside/Screens/OptionsPage.swift`
- `Freeside/App/DeviceService.swift`
- `Freeside/App/SampleData.swift`
- `Freeside/App/FreesideApp.swift`
- `Freeside/Engine/kexploit/nonce_probe.m`
- `Freeside/Engine/Freeside-Bridging-Header.h`
- `Freeside/App/Problem.swift`
- `README.md`, `DESIGN.md`, `docs/RESEARCH.md`

## Suggested architecture

- New `Freeside/AppleID/` (or `Freeside/Signing/`) folder for:
  - Apple account/auth client
  - Anisette provider/adapter
  - developer portal client (teams, certificates, devices, bundle IDs/App IDs, profiles)
  - keychain/session store
  - profile creation service (pure async, testable, no SwiftUI)
- Use `URLSession`; keep credentials out of `DeviceService` and engine logs.
- Add a small state/observer model (e.g. `@Observable` `AppleAccountStore`) injected via environment or singleton for Settings → Signing and OptionsPage.
- The engine should not need to know about Apple ID. It only receives the final `.mobileprovision` file path like any other saved profile.
- Save downloaded profiles into `Documents/SigningProfiles/<uuid>.mobileprovision` through the existing catalog so matching works immediately.
- Use the existing certificate's public key/serial to select the matching certificate in Apple's account. If certificate creation is added, use Security.framework/CryptoKit to generate a key pair and CSR; never export private keys off-device.

## Security and legal constraints

- No Apple ID passwords, 2FA codes, session cookies, auth tokens, certificates, private keys, provisioning profiles or personal IDs in the repository or docs.
- No Apple credentials in test files, logs, screenshots, crash reports or GitHub issues.
- Keychain access for tokens; clear on Sign out and when removing the certificate.
- Respect Apple's developer agreements and rate limits. Surface Apple's error messages as plain-language problems; put only redacted technical text in Logs.
- Check licenses before copying SideStore/AltStore/Anisette code. Freeside is AGPL-3.0; keep attribution and license notices.
- Do not create fake profiles or alter signed profiles locally. CoreTrust/AMFI reject them on iOS 27.

## Testing checklist

- Build unsigned: `bash scripts/build_unsigned_ipa.sh`; no signing assets in `build/Freeside.ipa`.
- Unit-test profile matching for exact ID, `bundle.TEAMID`, wildcard, and no match.
- On a real iPhone with a free/personal Apple account:
  - Sign in with Apple ID + 2FA; wrong password and wrong code show clear errors.
  - Create a profile for an app with no existing profile (e.g. Geometry).
  - Confirm the profile is saved in `Documents/SigningProfiles` and selected automatically.
  - Install/update with Use profile App ID on: Bundle ID and Signed as both show the app's matching App ID.
  - Install/update with Use profile App ID off: app keeps its Bundle ID and still signs with its matching profile (not another app's).
  - Verify existing Spotify + Spotify profile still works.
  - Enter background/foreground during auth; cancel; retry; sign out.
  - Confirm Logs and `freeside.log` contain no Apple password, 2FA code, token, cert/key or profile contents.
- Check free-account errors: App ID limit, profile limit, device limit, expired membership. Messages must be understandable.
- Test offline and Apple server errors.
- Run existing flows: install, update, uninstall, waiting after restart, device access, respring via lara-f2 WebKit method.
- Keep `build/Freeside.ipa` unsigned and update its SHA-256 in README/release notes.

## Acceptance criteria

1. A user with only an imported certificate can sign in to Apple inside Freeside with 2FA.
2. For an app with no matching profile, Freeside can create and save a valid Apple-signed provisioning profile for that app.
3. Toggling **Use profile App ID** on uses the app's matching profile for Bundle ID and signature, never another app's profile by accident.
4. Toggling it off keeps the app's Bundle ID while using the matching profile.
5. No credentials/certificates/profiles leak into logs, docs or the repo.
6. Existing install, update, uninstall, progress sheets, and multi-profile matching still work.
7. README/DESIGN/RESEARCH and screenshots explain the new Apple Account and **Create profile for this app** flow.


## Follow-up fixes after round 35

- **Start Device Access again:** pressing Start again while the engine is alive
  now reuses it instead of running the exploit a second time. Missing `amfid`
  and `installd` during preparation are pending, not fatal; the engine is not
  torn down when a compatibility patch fails, so Panic still works. `forcePanic`
  also starts the service first when the app was relaunched without kernel R/W.
- **Logs:** the repeated `sign in: …` and `iPhone ID …` debug lines are gone
  from new logs and filtered out of older copied logs.
- **Design preview:** all preview states start off; the signing toggle reflects
  only the pretend state and can be turned off; a reset row turns everything off.
