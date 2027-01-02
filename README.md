<p align="center">
  <img src="docs/github-thumbnail.png" alt="Freeside — on-device IPA signer and installer for iPhone" width="100%">
</p>

<h1 align="center">Freeside</h1>

<p align="center">
  <strong>Sign and install as many IPAs as you want — right from your iPhone</strong><br>
  <sub>A TrollStore-style on-device IPA signer and installer for iOS 27,<br>
  powered by the <a href="https://github.com/Ping-2o/lara-f2"><strong>lara-f2 / lara-nonce</strong></a> kernel R/W engine</sub>
</p>

<p align="center">
  <a href="https://github.com/Ping-2o/lara-f2"><img src="https://img.shields.io/badge/engine-lara--f2%20%2F%20lara--nonce-ff6b35" alt="Powered by lara-f2 / lara-nonce"></a>
  <img src="https://img.shields.io/badge/iOS-27.0.1%E2%80%9327.2.1-1f6feb" alt="iOS 27.0.1–27.2.1">
  <img src="https://img.shields.io/badge/device-arm64e%20iPhone%20(A12%2B)-111827" alt="arm64e iPhone (A12+)">
  <img src="https://img.shields.io/badge/license-AGPL--3.0-1f6feb" alt="AGPL-3.0">
</p>

<p align="center">
  Freeside re-signs apps with your own Apple Development identity, installs them through the system installer<br>
  and keeps them working across reboots after one tap of <strong>Start Device Access</strong>
</p>

## About

Freeside is an on-device IPA signer and installer for iPhone, built on the **lara-f2 / lara-nonce** kernel R/W engine. It signs apps with a development identity stored in the app, installs them through the system installer and keeps them working across reboots after a quick per-boot **Start Device Access**.

While Device Access is running there is no app or App ID limit and no 7-day refresh, so you can install as many IPAs as your storage allows. Before installing you can rename an app, change its bundle ID or version, pick a custom icon, inject `.dylib` or `.deb` tweaks, remove extensions or the Watch app, show files in Files, allow older iOS versions and remove device restrictions.

Freeside also includes AltStore, SideStore, UTM, Provenance and OatmealDome starter sources, a library with updates and in-place installs, uninstall, live logs, respring and panic utilities. The redesigned workflow checks what is missing before an install, explains every error in plain words, shows source screenshots and app details, and keeps install options for updates and reinstalls. The kernel engine and signed offset profile model come from the open-source lara-f2 / lara-nonce project, with Terminus-derived runtime pieces.

**Freeside is not made or approved by Apple.** Only install apps you trust and are allowed to use.

## What's new in 1.0.2

- **Create a certificate with your Apple ID.** Signing and Account have a **Certificate** card with **Create with Apple ID**, **Add a file** and **Your certificate** (password and **Save a copy**). The password has a Copy button and can also be copied by long-pressing it. Freeside makes the private key on the iPhone and asks Apple for a development certificate directly — a free Apple ID works. If Apple has no room for another certificate, Freeside lists the ones on the account and only replaces the one you choose. Added files are checked for a matching key, certificate expiry and password before anything old is removed.
- **Complete visual and workflow rewrite.** Flat cards, dark glass sheets, gliding titles, system typography, cover pages, own pop-ups and info sheets. Every engine error is mapped to a plain-language **Problem**, and an install asks for signing or a supported iOS version before it starts. Device Access gates installing, updating and uninstalling; adding and browsing your library stay available. Buttons never just fail: **Start and install**, **Start and update** and **Start and uninstall** start Device Access first and then go on by themselves. A restart in between keeps the waiting app on Home.
- **Apps, options and sources.** Reading IPA metadata, version comparison, remembered install options, profile-aware updates, source screenshots and release details, six starter sources, real update checks and **Update all** that keeps going past one failure.
- **Tweak library.** Save `.dylib` and `.deb` files under **Settings → App → Tweaks**, assign them to an app, see which apps actually have them installed, and undo a swipe-delete.
- **Ways back.** Undo bars after deleting a saved IPA or removing a source, **Show** after uninstalling a Freeside-installed app, per-field undo in Install options, and Undo all changes.
- **Progress with steps and outlines.** Preparing, Signing, Installing and Done come back with a moving marker, an outline around the app icon or around the whole sheet for Device Access and refresh, and a sheet that keeps its height.
- **Install options on installed apps.** An installed app's **Install options** and **Uninstall** sit together at the bottom of its page. When an update is waiting, the button says **Update** and the newer IPA and chosen options install together.
- **Bundle ID changes on installed apps.** Changing the Bundle ID or profile App ID of an app that is already installed now asks whether to **Update current one** (replace the old app and bring its data to the new Bundle ID) or **Install a second one**.
- **Use profile App ID reuses what you already have.** Turning it on now picks an App ID that is already on the Apple ID and fetches its profile without showing the intro flow again; the default profile fallback stays on Freeside's/imported profile instead of the latest Apple-ID profile.
- **Free-profile limit fixed for more than three apps.** Before installing, Freeside hides enough free-profile markers through the kernel R/W engine and restores them afterwards, so the install no longer stops with “maximum number of installed apps using a free developer profile” when other sideloaded apps are present.
- **Install progress and library fixes.** Install progress no longer jumps back from Installing to Signing, and library entries no longer disappear after a panic reboot.
- **Installs after long sessions.** Installing after Device Access has been running for hours no longer fails quickly with code -30 when `installd` has restarted in the background. Freeside now reads process names with checked kernel reads and falls back to the kernel PID hash table when the normal process list walk misses a daemon.
- **Downloads and files are checked before signing.** Freeside now verifies that a downloaded or chosen IPA really is a ZIP archive and rejects web pages, partial files and non-IPAs with a clear damaged/invalid IPA message. Signer failures are no longer mistaken for a missing certificate.
- **Clear certificate warning.** Before creating a new certificate, Freeside explains that it refreshes its own profile for the new certificate so every app keeps using that one profile, and warns that if SideStore, AltStore, Zeus, iLoader or another sideloader uses a different certificate, apps it signed can stop opening or updating until signed again. The certificate creation progress also shows **Refreshing Freeside's profile** as a visible step.
- **One Freeside profile signs every app.** The default fallback is Freeside's own profile, used through the in-memory `amfid` app-ID bypass so installing another app does not need another profile. No Apple ID sign-in is needed for that default setup. If you create a new certificate with an Apple ID, Freeside automatically renews its own App ID's profile for that certificate (reusing the App ID, not creating one per app). A profile made for an old certificate is never used. **Use profile App ID** stays off by default and remains the optional way to use another profile or App ID.
- **Library icons survive restarts.** Icons extracted from IPAs are kept by name in the current app container instead of an absolute path from an older container, and missing icons are read from the IPA again after an update or restart.
- **Profile App ID mismatch explained and one-tap fix.** If an app was installed with its own Bundle ID while signed with an explicit profile App ID, the app page explains the difference and offers **Use profile App ID and update**, which replaces it under the matching Bundle ID and keeps its data. After that the warning is gone.
- **Update reminder checked reliably.** Freeside checks GitHub Releases on launch and again when it becomes active, and presents the update sheet directly when a newer version is published.
- **Still sheets and pop-ups.** Password entry uses one field, so tapping **Show** or **Hide** no longer closes the keyboard or moves the sheet, and sheet glass no longer stretches on taps. Add a source keeps its suggestions and puts errors in place.
- **Hidden Design preview.** Triple-tap **Developed by enzoreael** in Settings → About to open it in any build. Preview switches always start off, reflect only the pretend state (never your real signing status), and **Turn all preview states off** resets them.
- **Research included.** The working and dead-end iOS 27 routes are documented in [docs/RESEARCH.md](docs/RESEARCH.md) and summarized under [Research notes](#research-notes).

### Screenshots: installing without Device Access

These previews show the one-tap flow: adding stays open, the button starts Device Access by itself, and a restart keeps the waiting app on Home.

| Not installed stays accessible | Added sheet starts Device Access | Uninstall asks and starts access |
| --- | --- | --- |
| <img src="docs/screenshots/apps-not-installed.png" width="260" alt="Apps Not installed shelf available without Device Access"> | <img src="docs/screenshots/added-start-and-install.png" width="260" alt="Added sheet with Start and install"> | <img src="docs/screenshots/uninstall-start-and-go.png" width="260" alt="Uninstall Ridge sheet with Start and uninstall"> |
| **Starting from a saved app** | **Waiting after a restart** | **Start Device Access alone** |
| <img src="docs/screenshots/need-access-sheet.png" width="260" alt="Start device access first sheet with Start and install"> | <img src="docs/screenshots/waiting-after-restart.png" width="260" alt="Home with Dune waiting to be installed and Start and install Dune"> | <img src="docs/screenshots/device-access-sheet.png" width="260" alt="Start Device Access progress sheet"> |

### Screenshots: Install options

Turning **Use profile App ID** on reuses an App ID already on the Apple ID and fetches its profile. Changing a Bundle ID on an installed app offers **Update current one** or **Install a second one**.

| Use profile App ID with an existing profile | Update current one or Install a second one |
| --- | --- |
| <img src="docs/screenshots/install-options-profile-switch-top.png" width="260" alt="Install options showing Use profile App ID switched on with the existing SoundCloud profile"> | <img src="docs/screenshots/install-options-update-or-second.png" width="260" alt="Install options asking Update current one or Install a second one after a Bundle ID change"> |

## Features

### On-device signing and installation

- Pick an `.ipa` from Files or place IPAs in Freeside's Documents folder, which is visible in the Files app.
- **Adding and browsing work before Device Access starts; installing, updating and uninstalling start it when needed.** Apps and **Not installed** stay accessible, the plus button picks an IPA, and shared `.ipa` files are copied into the library. On the added sheet, the main button becomes **Start and install** (or **Start and update** / **Start and install again**) with one quiet line: **Device access isn't running so it starts first**. It starts Device Access and then goes on by itself; **Install options** and **Later** stay active. Without a certificate the sheet offers **Set Up Signing** and continues after signing. App cards and app pages stay clean: tapping Install/Update opens the **Start device access first** sheet with **Start and install**, and uninstalling without access opens **Uninstall <app>?** with **Start and uninstall**. OptionsPage's button also says **Start and install** and starts no extra question in between.
- **Waiting after a restart.** If Device Access has to restart the phone in the middle of an install or update, Freeside saves the waiting app and job before the restart. After the phone boots, Home says **<App> is waiting to be installed/updated** and its main button is **Start and install <App>** with the app icon. **Only start device access** forgets the waiting app. The waiting job clears when the install succeeds or the app is deleted.
- Freeside reads the app name, bundle ID, version, minimum iOS version and icon from the IPA and compares its version with an installed copy before offering install, update or going back to an older version.
- Before installing, Freeside re-signs every nested bundle, app extension and framework with your development certificate and provisioning profile, then installs the package through `MobileInstallation`.
- **Extensions, widgets, notification services and other app extensions work.** Freeside injects a small runtime shim into target apps and their extensions. The shim redirects the app's app-group container and app-group `UserDefaults` lookups to the app group granted by your provisioning profile, so host apps and extensions still share data even when the original IPA used a different team's app-group identifier. Keychain groups are remapped to your team as well — including modded IPAs whose keychain prefix differs from their team identifier (for example SpotifyGlass builds).
- **Use a provisioning profile that includes App Groups.** In Xcode, enable the **App Groups** capability for the App ID used to sign Freeside (or import the profile from an app whose profile already has an app group), refresh the profile and import it under **Settings → Signing → Certificate**. Freeside automatically picks the granted group from the signed app's entitlements. If the imported profile has no app group, apps still install, but their widgets and extensions may not be able to share data.
- **App ID in the signature.** If your provisioning profile uses a wildcard App ID (`TEAM.*`), Freeside signs every target app and extension with its real bundle identifier as `application-identifier` (`TEAM.<bundle id>`), so iOS services such as widgets, Now Playing and extensions match the installed app. Profiles with an explicit App ID (for example free personal-team profiles) only permit their own `application-identifier`; iOS rejects any other value at install time, so signed apps keep the profile's App ID. To give signed apps their own App ID, import a provisioning profile with a wildcard App ID.
- **Use profile App ID and Spoof App ID.** With an explicit App ID profile, two Install options help with app identity. Freeside keeps every provisioning profile and automatically signs each app with the profile whose App ID matches that app's Bundle ID (or a wildcard profile). Profiles can be imported or created with an Apple ID (optional, see **Signing identity**). **Use profile App ID** is off by default and keeps the app's own Bundle ID; turn it on to set the app's Bundle ID (and extensions) to that matching profile's explicit App ID so Bundle ID and Signed App ID match for Now Playing and password autofill. If the App ID already exists on the linked Apple ID, turning the switch on selects it and fetches its profile directly. If no profile for the app exists, the active Freeside/default profile is still used and the warning explains that its App ID belongs to another app; installing with the switch off never requires an Apple ID or a new App ID. **Spoof App ID** keeps the Bundle ID and signature as they are but makes checks inside the app see `TEAM.<bundle id>` as its `application-identifier`; system services outside the app still use the signed App ID.
- **Bundle ID vs Signed App ID.** Installed app pages show both the **Bundle ID** and the **Signed App ID** (`application-identifier`). With an explicit App ID profile these differ: the Apps list marks the app with a warning and the app page explains the mismatch. iOS resolves App-ID lookups (the lock screen Now Playing card, password autofill prompts and similar system prompts) to the app whose Bundle ID matches the signed App ID, which can be another app installed under the profile's App ID. For a fully independent app, use a wildcard profile, turn on **Use profile App ID**, or import a profile whose App ID matches the app's Bundle ID.
- **Sideload shim for app groups and keychain.** The injected `libfreesidegroups.dylib` gives re-signed apps a working app-group container even when the free profile grants no App Groups (using `Documents/FakeGroupContainers`), and redirects `kSecAttrAccessGroup` keychain queries to the app's allowed keychain group. **Spoof App ID** additionally makes the app see its original `TEAM.bundle` application-identifier. This is the same set of fixes Sideloadly's Sideload Spoofer applies, implemented in open source without a substrate dependency.
- **App files and cache clearing.** On an installed app's page, **Files** opens the app's data container and bundle with a file browser. Folders open in place, images show thumbnails and a large preview, text and plist files open as text, and single files or folders can be deleted. **Clear cache** empties `Library/Caches` and `tmp`; **Clear all data** empties the app's saved files, settings, cache and keychain login while keeping the app installed. The injected runtime shim clears the app's private keychain group on its next launch. Both ask first and need Device Access.
- **Pairing on the iPhone.** On iOS 27 Freeside can create the pairing file itself: it announces `_remotepairing-pairable-host._tcp` (see the Info.plist keys), answers only this iPhone, checks the six-digit code, saves `Documents/pairingFile.plist` and continues to profile creation automatically. Account → **This iPhone → Pairing file** shows whether Freeside knows the phone, lets you pair again or remove the file, or pick an existing pairing file. Below iOS 27 only picking a file is offered.
- **Updates across signing identities.** When an app with the same Bundle ID was signed by another team or came from the App Store, Freeside offers **Update <app>** with **Keep both** as the second choice. The old copy is replaced only while the new one installs; the engine first backs up its data container and old app bundle, removes the old copy, installs the new signed copy and restores the data into the fresh container (rolling back if that fails). A just-shared IPA for the same app asks the same question once.
- **Clean logs.** The recurring `sign in: … works` and `iPhone ID not known yet / ready for profiles` debug lines are no longer written, and copied logs also filter them out of older saved logs.
- **Clear warnings and real examples.** Install options show a red warning when **Use profile App ID** would change the app to an unrelated App ID (for example a profile for another app), when the Bundle ID is empty or malformed, or when an option has no effect with the selected profile. Each option's info button uses the current app's real Bundle ID, name and profile values in its example so the difference is visible before installing.
- **Installed app details.** An installed app's page shows Version, Build, Bundle ID, Signed App ID, Team ID, Type (Freesided, Sideloaded or App Store/system), the embedded provisioning profile, Size and minimum iOS when known, plus any saved settings that will be reused on updates. Profile or app expiry dates are never shown; the profile fallback still handles expiry, and expired certificates or profiles only appear as an install problem.
- **Install as many apps as you want** — Device Access allows unlimited installs with the active profile, limited only by device storage. Creating new Apple App IDs for per-app matching is optional and follows Apple's own account limit: **10 new App IDs per rolling 7 days** on a free Personal Team; reusing an existing App ID or profile costs no new slot. Each installed app keeps its own bundle ID and can ship extensions, frameworks and Watch apps.
- Installed apps appear in **Apps → Installed** and on the Home Screen as normal apps.
- Uninstall from the app page, or swipe a card and tap **Uninstall**. In-app uninstall also works while Device Access is running. When Freeside installed the app, its IPA comes back under **Not installed** so it can be installed again; when an uninstall fails the app stays in the list and a pop-up says why.

### App library, filters and updates

- **Apps** has three shelves: **Installed**, **Not installed** (your saved IPA library) and **Updates**.
- **Installed** filters:
  - **Sideloaded & Freesided** (default) — developer-account apps and Freeside-installed apps; App Store and system apps are hidden.
  - **Sideloaded** — other developer-account apps (for example apps installed with Xcode or another sideloading tool).
  - **Freesided** — apps signed with Freeside's embedded profile and installed by Freeside.
  - **All apps** — every installed app.
  - **App Store and system** — everything that is not sideloaded.
- Apps installed by Freeside show a green swallow badge with **Freesided** and the bundle ID. Other sideloaded apps show a blue install icon with **Sideloaded** and the bundle ID. Freeside itself shows as **Sideloaded** when you sideload it. Freeside recognises its own installs by the signing profile embedded in the app.
- An incoming IPA joins the library and its sheet checks the installed copy: a newer version offers **Update** with both versions side by side, the same version offers **Install again**, an older version offers **Go back**, and a new bundle offers **Install**. **Install options** and **Later** stay underneath. Source catalogs are also checked for newer versions and fill **Updates** and the tab badge.
- **Settings are remembered per app.** Freeside keeps the options used for each original IPA Bundle ID after installing. A newer version, a shared copy of the same IPA or an update from a source gets those settings automatically, and the install sheet, the app page and the What's new area show them so it is clear what will happen. The saved settings still appear once on an installed app's page when it has no pending update.
- If an IPA's Bundle ID already belongs to a Freeside-installed app, the install sheet, app page and Install options show what installing will do, including the installed and incoming versions.
- If an IPA's Bundle ID is already installed with a different signing identity, Freeside still offers **Update** / **Install again** for the matching installed app instead of refusing it. When iOS rejects the direct upgrade because the application-identifier changed, Freeside backs up the app's data container and old app bundle, removes the old copy, installs the new signed copy, and restores the data into the fresh container. If anything fails it rolls back to the old app and keeps the backup; change the **Bundle ID** in Install options to install alongside it instead.
- `.ipa` files can be shared to Freeside from Files or another app's share sheet. Freeside copies the file into its library and opens the install sheet directly.
- Swipe a card left in **Installed** to reveal **Uninstall**, or in **Not installed** to reveal **Delete**. Those red buttons act straight away; the app page and the hold menu still ask first. The delete button removes the library entry; uninstall removes the app from the phone. Uninstalling never removes a failed app from the list: it stays put and a pop-up explains what to do.
- Saved IPAs stay in **Not installed** for later. Freeside-installed apps keep their IPA so uninstalling moves them back there; you can also remove an entry from the library without uninstalling anything.
- **Update all** goes on when one app fails, skips apps that already updated on a retry, and names the app that failed. **Refresh** reloads installed apps and checks sources for updates.
- Freeside cannot uninstall or delete itself; its app page links to GitHub instead.

### Install options

Open an app page and choose **Install options** to change what gets installed. Options are saved with the library entry. See [Install options](#install-options) for the full list.

### Sources

- Freeside starts with starter sources (AltStore, SideStore Team Picks, UTM, Provenance and OatmealDome). A phone that already has a saved source list keeps it, and whatever you remove stays removed. Three more good sources are suggested in **Add a source**.
- Add sources in AltStore source format — the same JSON format used by AltStore, SideStore and Feather.
- Paste an `https://` source URL or an `altstore://`, `sidestore://` or `feather://` link. Links that fail say whether you are offline, the link is wrong or the source is not answering.
- Browse each source and search across all sources. An app opened from a source shows its screenshots, tagline, full description, release notes, release date and needed iOS version; tapping a screenshot opens it large. Installed apps stay short and get their description from a source that knows the bundle ID.
- Sources and their last fetched catalogs are saved on the phone. They refresh on launch after six hours, and pull-to-refresh checks for new versions too. Copy an address or remove a source from its page or long-press menu.
- The Sources page shows **Latest updates** from your sources alongside the source list.

### Live logs and utilities

- Engine output is captured live in the in-app console, shown on Home and in **Logs**, in every build. Lines can be copied or shared, and the console is mirrored to `Documents/freeside.log` so support logs include the full MobileInstallation error reason (error domain, code, message and failing bundle). **Copy full log** and **Share full log** export the persistent log from this and earlier launches with a Freeside version, iOS build, device model and signing profile App ID header so a shared log is useful on its own.
- **Logs** opens at the newest line, has an **Only problems** filter that keeps warnings and errors under the command they belong to, and marks each command with whether it went fine, had warnings or had errors. Every message, warning and problem on screen is plain language; engine details stay in the log.
- **Settings → Help** has **Logs** and **Report a problem**. Report a problem asks first because GitHub is public, copies the full log, then opens a new issue.
- **Settings → App → Tweaks** keeps every `.dylib` and `.deb` added on the phone. Add several at once, delete one with a swipe and **Undo** for a few seconds, or tap **Add to app** to put it into an app's Install options. Each tweak shows which apps use it and whether it is really in the installed copy or still waits for the next install.
- Deleting a saved IPA or removing a source shows a small **Undo** bar for six seconds. The IPA file stays in Documents, so Undo always restores the library entry; removing a source can be undone the same way.
- **Progress sheets** show the four steps again (Preparing, Signing, Installing, Done; or five with tweaks and three for Device Access), a moving highlight behind the current step, and an outline that closes around the app icon or around the whole sheet for Device Access and refresh. The outline is blue while it runs, green when it worked and red where it failed. The sheet keeps its height when it finishes.
- **Respring** uses the lara-f2 WebKit respring method from @neonmodder123 and @skadz108, the same working method as lara-f2.
- **Panic** forces a kernel panic by writing into read-only kernel text and restarts the phone after a confirmation. If Freeside was relaunched and no longer has kernel R/W in this process, Panic starts the service first so it still works. It is a diagnostic utility, not a normal action.
- **Start Device Access again is safe.** Once Device Access is running, pressing **Start again** reuses the live engine and never runs the exploit a second time or tears it down when a compatibility patch is pending. Missing `amfid` / `installd` processes on iOS 27 are treated as pending and retried before installs, so Panic stays available even if a patch has to wait.

### Signing identity

- A signed build made with `scripts/build.sh` already has your signing certificate, key, profile and entitlements embedded.
- If you installed the unsigned release IPA with Zeus, AltStore, SideStore, Sideloadly, Feather or another sideloading tool, Freeside has no private key yet. Open **Settings → Signing → Certificate** (or the Signing row on Home) and add the same signing identity you used:
  - Tap **Add a file** and pick a `.p12` with its password, or pick separate PEM certificate and private key files (together or one after the other). Freeside checks the password, key and expiry before saving, and the old certificate stays until the new one is saved.
  - Choose your `.mobileprovision` profile if Freeside does not already carry the profile that signed it, or to switch signing profiles. Importing saves the profile alongside your other profiles; add one profile for each app that needs its own App ID. Freeside automatically matches an app to the profile whose App ID belongs to that app (with a wildcard profile as fallback), and the Signing page lists all saved profiles. An imported profile takes priority over the profile embedded in Freeside and brings its own entitlements. For widgets/extensions to share data, this profile must include at least one granted App Group (enable **App Groups** for the App ID in Xcode and refresh the profile).
  - **Or sign in with an Apple ID** (optional) from the account card at the top of **Settings**. Freeside signs in directly with Apple using SRP and 2FA, sends the password only to Apple and never saves it, and keeps the session in the Keychain. It can create a profile for an app that has none — including a new App ID or one already on the Apple ID — and can register this iPhone. Anisette proof comes from public servers (the iPhone-source option is not bundled). Signing is optional and installing with **Use profile App ID** off never needs it. The first tap costs at most one new App ID; free accounts get **10 new App IDs per rolling 7 days**, while reusing an existing App ID costs nothing. Deleting an App ID does not reset the limit. Creating a profile needs this iPhone's UDID (Apple writes it into the profile). On iOS 27 Freeside can make that pairing file on the iPhone: **Pair your iPhone once**, then in Settings → Privacy & Security → Developer Mode tap **Pair with Freeside** and type the six-digit code Freeside shows. On older iOS versions pick an existing `.plist` / `.mobiledevicepairing` pairing file instead. Profiles you import or certificates you use do not need pairing.
  - Use **SideStore** or **AltStore** under **Or get it from** to open the store, accept its certificate export prompt and have the `.p12` and password handed straight back to Freeside. If the store sends no certificate, Freeside says **No certificate came back**.
  - Use **Zeus** for Zeus: export the certificate on Zeus's Certificate page, choose `Zeus Certificate.p12` and enter the password Zeus shows.
  - Imported files are copied into Freeside's Documents folder, stay on the phone and are used to re-sign IPAs on-device. They are flushed to disk immediately so they survive an immediate panic/reboot.
  - Removing the certificate asks first and keeps installed apps, but installing and updating stop until a certificate is added again.
- The Signing page shows whether a certificate and profile are **Added**, **Built in** or **Missing**, and is **Ready** when both are available. The Home status row is also labelled **Signing**. Problems with files or passwords are shown as pop-ups on that page instead of red text at the bottom.
- **Export or import your certificate.** The **Certificate** card on Account and Signing shows **Your certificate**, where its password can be shown or copied and **Save a copy** opens the system share sheet to save a password-protected `.p12` or send it to another signing app. **Add a file** imports a `.p12` with its password, or PEM certificate and key. **Create with Apple ID** makes a new certificate directly with a free or paid Apple ID; if Apple has no room, you pick which old certificate it replaces.
- Signing comes first: while it isn't set up, Home's main button is blue **Set Up Signing** and only opens the Signing page — it never starts Device Access. Once signing is **Ready**, the button becomes **Start Device Access**, and green **Ready** after a successful start. Inside a container the Signing row, import rows and main button are disabled and grayed out.
- The Signing page puts **Pick the files** first and **Or get it from** second, and each option has an explanation sheet. The **Install** flow asks for signing and Device Access before installing when either is missing, then continues by itself.
- Freeside must be installed directly (Zeus, SideStore, AltStore and similar). It isn't supported inside zContainer or LiveContainer. Home shows a container-specific notice (zContainer or LiveContainer) in a fully expanded banner, so users know to install Freeside directly.

### Update reminder

- On launch Freeside checks [GitHub Releases](https://github.com/enzoreael/freeside/releases) for a newer Freeside version.
- When a newer release exists, the version in **Settings → App → Version** turns orange.
- A small dismissible reminder appears on launch with the new version, both versions side by side, a **See what's new** button and a **Later** button. It returns on the next launch until Freeside is updated.
- If the phone is offline or GitHub can't be reached, the check stays silent.

### Per-boot device access

- Freeside does **not** start automatically. Open it after a reboot and tap **Start Device Access**.
- While starting, Device Access shows gray **Starting**. It turns green **Running** only when preparation has finished.
- Backgrounding Freeside keeps Device Access alive. The kernel carrier socket is closed while idle, so the app can sit in the background safely.
- Force-quitting Freeside or rebooting ends Device Access; open Freeside and tap **Start Device Access** again.
- Do not force-close Freeside while **Start Device Access** or an install is in progress. The kernel carrier is open during that work and killing the app at that moment can panic the kernel.
- When **Profile** says **Restart Needed**, the orange **Restart iPhone** button on Home asks first, then forces a kernel panic so the phone reboots cleanly, and changes to **Restarting** with a spinner until the phone reboots. After it boots, open Freeside and tap **Start Device Access** again.
- The first time Freeside writes the profile-expiry preference, iOS needs one restart to load it. Home and Profile show **Restart Needed** until then. Freeside writes the preference for both its embedded profile and any imported profile, so re-adding or switching the signing profile won’t ask for another reboot. Restart once, open Freeside and tap **Start Device Access** again; after that Profile shows **Active**.
- A failed start says **This happens now and then so just try again**. If it fails twice in a row, Freeside asks for a phone restart before trying again.

## Support

| | |
| --- | --- |
| **iPhone** | arm64e iPhone with A12 Bionic or later |
| **iOS** | 27.0.1 – 27.2.1 |
| **Verified on** | iPhone 13 Pro (`iPhone14,2`) running iOS 27.0.1 (`24A446`); iPhone 15 Pro (`iPhone16,1`) running iOS 27.2.1 (`24B156`) |
| **Device requirements** | Developer Mode enabled; phone unlocked while starting Device Access and installing |

Freeside stays on your current iOS version. Do not update beyond the supported range; the engine's slide-leak trigger is fixed in later releases.

### Compatibility details

- The kernel engine validates a signed per-device, per-iOS-build offset profile and fails closed with a readable message for unknown or incomplete combinations.
- The bundled offline fallback profile (`Freeside/Engine/Resources/offset_profile_fallback.json`) covers **iPhone14,2 on iOS 27.0.1 build 24A446** only.
- Other supported device and build combinations download a signed offset profile from the lara-f2 profile service on first use (an internet connection is needed once, then the verified profile is cached).
- Freeside-specific system patches (AMFI entitlement gate, free-profile tracker bypass, installd SPI redirection and profile expiry) currently target **iOS 27.0.1 build 24A446** and **iOS 27.2.1 build 24B156**. The UI accepts 27.0.1 – 27.2.1, and remote signed profiles can cover more device/build combinations, but builds other than those two should be treated as experimental until the Freeside patches are updated for them.
- If `Start Device Access` reports the iPhone or iOS version is not supported yet, there is no usable profile for that combination.

## How to use Freeside

> [!IMPORTANT]
> GitHub release builds are **unsigned** and must be signed with your own Apple Development identity before installing. A working on-device signer embeds your signing certificate, private key and provisioning profile, so builds made with your identity should never be shared.

1. **Get Freeside.** Download the unsigned `Freeside.ipa` from [Releases](https://github.com/enzoreael/freeside/releases) and sign it with your own Apple Development identity using AltStore, SideStore, Feather, Sideloadly or Xcode. For on-device IPA signing with your own signing assets embedded, build Freeside from source (see [Build from source](#build-from-source)).
2. **Set up signing** if the blue Home button says **Set Up Signing**. Add your `.p12` and password, or PEM certificate and key, plus your profile. Once signing says **Ready**, tap **Start Device Access** on Home and wait until Device Access shows **Running**. Keep the phone unlocked.
3. **Finish first-time setup** if Home says `Restart your iPhone once to finish` or **Profile** says **Restart Needed**. Tap **Restart iPhone**, let the phone restart, open Freeside and tap **Start Device Access** again.
4. **Add an IPA.** On **Apps**, tap **+** and choose **Browse files** to pick an `.ipa` from Files. You can also put IPAs in the Freeside folder under **Files → On My iPhone → Freeside**, or share an `.ipa` to Freeside from Files or another app. Freeside reads the app's name, bundle ID, version and icon, adds it to your library and opens the install sheet.
5. **Install it.** The sheet offers **Install**, **Update**, **Install again** or **Go back** depending on what is already on the phone, with **Install options** and **Later** underneath. Freeside asks for signing or Device Access first if either is missing, then continues on its own.
6. **Change install options** before installing if needed: tap **Install options** in the install sheet, or open the app page (from the library or a source) and tap **Install options**. The Bundle ID is blue because it is the setting that decides the app's identity, and the line under the switches shows the Bundle ID that will be installed without changing the page height.
7. **Install from sources** on the **Sources** tab: starter sources are already there, and **+** adds an AltStore, SideStore or Feather source link. Browse or search its apps, and open an app from a source for screenshots and the full description before installing.
8. **Update apps** from **Apps → Updates** or the **Update** button on an app's page. Tap **Update all** for several apps. Newer versions install in place, keep app data and reuse the settings saved for that app; the What's new section shows those settings before you install.
9. **Uninstall an app** from its app page with **Uninstall**, swipe its card and tap **Uninstall**, or remove it from the Home Screen. Uninstalling deletes the app and its data. If Freeside installed it, the IPA returns to **Not installed** so you can install it again.
10. **After a reboot** (or force-quitting Freeside), open Freeside and tap **Start Device Access** again.

### Home and status reference

| Status | Meaning |
| --- | --- |
| **Device Access: Running** | The kernel engine is prepared and ready for this boot |
| **Device Access: Not Running** | Tap **Start Device Access** |
| **Device Access: Starting** | Preparation is running; wait for it to finish |
| **Device Access: Failed** | Preparation failed; try again or check the log. Two failures in a row ask for a phone restart |
| **Compatibility** | Current iOS version in green when supported, red when not supported |
| **Profile: Checking** | Freeside is checking the provisioning profile state |
| **Profile: Active** | Profile expiry relaxation is active |
| **Profile: Restart Needed** | Tap **Restart iPhone** once to activate the expiry preference |
| **Profile: Not Active / Failed** | Start Device Access or check the log |
| **Signing: Ready** | A certificate and profile are available for on-device signing |
| **Signing: Setup Needed** | Tap the row, or the blue **Set Up Signing** button, to import your certificate and profile. Device Access cannot start until signing is Ready |

## Install options

Install options are set from the install sheet, or for an installed app from the **Install options** button next to **Uninstall** at the bottom of its page. They are kept with the library entry and remembered per app Bundle ID after installing, so updates and shared copies of the same IPA reuse them. Installing an update uses the newer IPA and the chosen options together. Every option has a small info button that explains what it does using the current app's real name, Bundle ID and profile values. The line under the switches always reserves its height and turns red with a warning icon when the chosen profile App ID does not match the app, the Bundle ID is invalid, or an option would have no effect.

| Option | What it does |
| --- | --- |
| **Name** | Replaces the app's display name on the Home Screen |
| **Bundle ID** | Shown in blue. Replaces `CFBundleIdentifier` before signing. Use a different ID to install a copy alongside the original |
| **Version** | Replaces the app's short version string |
| **Icon** | Replaces the app icon with a picture chosen from your photo library or Files, resized to a square 1024×1024 PNG. Some apps that use asset catalogs or alternate icon schemes may keep their original icon; a respring refreshes the Home Screen cache |
| **Tweaks** | Add one or more `.dylib` files or `.deb` packages, or reuse ones saved under **Settings → App → Tweaks**. Freeside injects the `.dylib` files into the app (for `.deb`, it extracts `.dylib` files from `data.tar.*`). A tweak whose file is missing shows in orange and Install waits until you add it again or remove it from the list. No Substrate or ElleKit runtime is bundled; tweaks must work with the injected dylib alone or you must inject their dependencies too |
| **Use profile App ID** | Off by default. Uses the saved or Apple-ID-created profile whose App ID matches this app (or a wildcard profile) and sets the app and extension Bundle IDs to that profile's explicit App ID so Bundle ID and Signed App ID match for Now Playing and password autofill. Turning it on when the Apple ID already has the App ID selects it and fetches its profile directly; without a matching App ID it offers **Create profile** (Apple ID sign-in/2FA) or lets you pick an App ID already on the account. When off, the app keeps its own Bundle ID while still signing with its matching profile. If no matching profile exists, the active profile is used; installing with the switch off costs no App ID and needs no account |
| **Spoof App ID** | Makes checks inside the app see `TEAM.<bundle id>` as its `application-identifier` while the signature keeps the profile App ID. System services outside the app still use the signed App ID |
| **Remove extensions** | Removes app extensions from the bundle. Widgets and share/notification extensions will stop working |
| **Remove Watch app** | Removes the embedded Watch app |
| **Show in Files** | Enables document sharing so the app's documents appear in the Files app |
| **Allow older iOS** | Lowers `MinimumOSVersion` to 15.0. The app may crash on older iOS releases if it calls newer APIs |
| **Allow any device** | Removes `UISupportedDevices` so the app can be installed on devices it was not originally restricted to |

Freeside applies the changes during signing. Reset returns the options to the app's original values.

## Sources and updates

- Source links are parsed as AltStore-format JSON. Supported link schemes are `https://`, `altstore://`, `altstore-classic://`, `sidestore://` and `feather://`.
- Source catalogs are cached on the phone and refresh on launch after six hours. Pull to refresh on the Sources page also runs the update check. The app shows whether a source is loading, how many apps it has, or that it is not answering so its list may be old.
- For installed apps, Freeside checks source catalogs for a newer version and adds it as a pending update. It matches the installed Bundle ID directly or through remembered install options when **Use profile App ID** changed the Bundle ID. Importing an IPA for an installed Bundle ID reads its version and offers update, install again or going back.
- Pending updates are stored by installed Bundle ID and persist across app launches. Installing an update removes the pending update, keeps the app's data and reuses the settings remembered for that app's original Bundle ID. **Update all** names any app that failed and goes on with the rest.
- Removing a source leaves installed apps alone but stops future update checks from that source. Starter sources are only added on a phone without a saved source list, so a removed one stays removed.

## How it works

At a high level:

1. **Per-boot preparation.** **Start Device Access** selects and verifies the offset profile for this device and iOS build, starts the lara-f2 data-only kernel R/W engine, applies the compatibility settings (AMFI entitlement gate, free-profile tracker bypass, installd SPI redirection and profile-expiry relaxation), then closes the kernel carrier socket while idle.
2. **Signing.** When you install an IPA, Freeside unpacks it, reads the app metadata and applies install options. `zsign` re-signs the app and all nested code with the certificate, private key, provisioning profile and entitlements embedded in the app at build time. The signed package is written back to an IPA.
3. **Installation.** Freeside hands the signed package to `MobileInstallation`'s `MIInstallerClient`. Installd's MobileInstallation SPI entitlement check is redirected only for the duration of Freeside's own install/uninstall call and restored immediately afterward, so normal iOS installs and uninstalls keep working while Device Access is running.
4. **Uninstall.** Freeside calls `MobileInstallation`'s uninstall method with a legacy options dictionary while the SPI patch is applied, then restores the original strings.
5. **Profile expiry.** Freeside writes the `relaxProfileExpiry-<profile UUID>` preference for its embedded provisioning profile so Freeside and the apps it signs keep launching after the development profile would expire.
6. **Reboot.** Kernel patches are in-memory only and disappear on restart. Installed apps, their data, permissions and Freeside's library stay on the phone. After a reboot, open Freeside and start Device Access again.

## Build from source

### Requirements

- macOS with **Xcode 26.6 or later** (iOS 27 SDK)
- An Apple Development signing identity and a provisioning profile that allows the device you install on
- A connected iPhone with Developer Mode enabled
- The repository contains **no** signing identity, provisioning profile, certificate, private key, IPA or device identifier. You provide your own in a local directory outside the repository.

### 1. Create the local signing directory

By default `scripts/build.sh` reads from `../.freeside-local` next to the repo. Set `FREESIDE_LOCAL_DIR` to use another directory.

```text
.freeside-local/
  config.env
  profile.mobileprovision
  entitlements.plist
  signing_cert.pem
  signing_key.pem
```

`config.env`:

```sh
BUNDLE_ID=com.example.freeside
TEAM_ID=ABCDE12345
SIGN_IDENTITY="Apple Development: you@example.com (XXXXXXXXXX)"
```

- `BUNDLE_ID` is the bundle ID of your Freeside build. The Xcode project defaults to `com.freeside.app`; the build script overrides it with `BUNDLE_ID` from `config.env` so it matches your provisioning profile.
- `TEAM_ID` is your Apple Developer team ID.
- `SIGN_IDENTITY` is the name of your Apple Development certificate in the login keychain (`security find-identity -v -p codesigning`).

`profile.mobileprovision` is an Apple Development provisioning profile for `BUNDLE_ID`. `signing_cert.pem` and `signing_key.pem` are your development certificate and its matching private key in PEM form.

`entitlements.plist` must match your profile. Example:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>application-identifier</key>
    <string>ABCDE12345.com.example.freeside</string>
    <key>com.apple.developer.team-identifier</key>
    <string>ABCDE12345</string>
    <key>get-task-allow</key>
    <true/>
    <key>keychain-access-groups</key>
    <array>
        <string>ABCDE12345.*</string>
    </array>
</dict>
</plist>
```

> The engine redirects installd's SPI entitlement check to `keychain-access-groups` and compares it with `<TEAM_ID>.*` from the embedded profile's `TeamIdentifier`, so the wildcard keychain-access-groups entry is required.

> `entitlements.plist` describes the identity Freeside itself is built with. When Freeside signs another app, it normalizes the entitlements per bundle. With a wildcard App ID profile (`ABCDE12345.*`), each target app and extension is signed with its real bundle ID (`ABCDE12345.com.example.app`) as `application-identifier`. With an explicit App ID profile, iOS requires the profile's exact App ID, so signed apps keep that value; use a wildcard App ID profile if you need each target to carry its own App ID.

### 2. Build

```sh
./scripts/build.sh
```

The script builds `Freeside.app`, embeds the runtime libraries and copies the signing assets into the built bundle, then signs the app. The result is written to:

```text
build/DerivedData/Build/Products/Release-iphoneos/Freeside.app
```

`FREESIDE_DERIVED_DATA` overrides the DerivedData path. Build logs are written to `${TMPDIR:-/tmp}/freeside_build.log`.

For an unsigned build with the default `com.freeside.app` bundle ID and no local signing material:

```sh
./scripts/build_unsigned_ipa.sh
```

That writes `build/Freeside.ipa`. The unsigned IPA contains no signing identity, certificate, key or provisioning profile.

### 3. Install on the iPhone

```sh
xcrun devicectl device install app --device <device-id> \
  build/DerivedData/Build/Products/Release-iphoneos/Freeside.app
```

You can also install the built app with Xcode. See [`scripts/README.md`](scripts/README.md) for signing setup details.

> If Xcode's asset compiler (`actool`) fails with `Operation not permitted` inside a synced or protected folder such as Desktop, copy the repository to a local path such as `~/Developer/freeside` or `/private/tmp/freeside` and build there.

## Releases

- Release IPAs are built with `scripts/build_unsigned_ipa.sh` and attached to GitHub Releases, the same unsigned release style used by lara-f2.
- You can build the same unsigned IPA locally with `./scripts/build_unsigned_ipa.sh` (default bundle ID `com.freeside.app`).
- Release IPAs are unsigned and contain no signing identity, certificate, private key, provisioning profile, personal ID or device identifier. Sign the IPA with your own Apple Development identity before installing it on a device.
- On-device IPA re-signing needs a signing certificate, private key and provisioning profile inside Freeside. Build from source with your local `../.freeside-local` directory, or import the same identity you used to sign Freeside under **Settings → Signing → Certificate** (`.p12` + password or PEM certificate/key, plus your `.mobileprovision` if needed). An unsigned release IPA signed by another tool such as Zeus or Feather has no signing identity until you import or add those files, so installing an app fails with code -20. Make sure the imported/embedded provisioning profile includes an App Group so Freeside's app-group shim can make widgets and extensions share data.

## Project layout

| Path | Contents |
| --- | --- |
| `Freeside/App/` | SwiftUI app state, `DeviceService` engine wrapper, app library, log capture |
| `Freeside/Screens/` | Home, Apps, App page, Install options, Sources, Settings, Logs, install and verify sheets |
| `Freeside/DesignSystem/` | Visual system, icons, glass components, covers, progress sheet, top blur |
| `Freeside/Sources/` | AltStore-format source reader and saved sources |
| `Freeside/Engine/` | Engine bridge header, remote signed-profile updater, bundled fallback profile |
| `docs/RESEARCH.md` | iOS 27.0.1 research notes, including failed routes and safety boundaries |
| `Freeside/Engine/kexploit/` | lara-f2 / Terminus-derived kernel R/W engine, compatibility patches, signing/install helpers, app metadata helpers |
| `ThirdParty/ios-arm64e/` | Prebuilt arm64e static libraries and runtime dylibs (`libxpf`, `libgrabkernel2`, OpenSSL, zsign wrapper) |
| `ThirdParty/zsign/` | zsign wrapper and patch used for on-device IPA signing |
| `ThirdParty/groupshim/` | App-group runtime shim source and prebuilt dylib injected into target apps and extensions |
| `ThirdParty/licenses/` | Third-party license texts |
| `scripts/` | Signed build script, unsigned IPA packaging script and signing setup notes |
| `docs/` | README banner and GitHub social preview image |
| `DESIGN.md` | UI and interaction design notes |

## Engine bridge

The Swift UI talks to the engine through `Freeside/Engine/Freeside-Bridging-Header.h`. Main entry points implemented in `Freeside/Engine/kexploit/nonce_probe.m`:

| Function | Purpose |
| --- | --- |
| `ds_set_ui_mode`, `ds_set_stage_callback`, `ds_get_stage` | UI logging mode, stage callback and current stage |
| `ds_run`, `ds_fini`, `ds_is_ready` | Start, stop and query the kernel R/W engine |
| `ds_resume_carrier`, `ds_suspend_carrier`, `ds_carrier_active`, `ds_clear_carrier_suspension` | Open and close the kernel socket carrier around engine work |
| `ds_prepare_all` | Per-boot preparation: compatibility patches and profile expiry |
| `ds_ipa_install_path` | Sign and install an IPA with the current install options |
| `ds_set_install_options` | Set the options for the next install |
| `ds_uninstall_app` | Uninstall an app by bundle ID through `MobileInstallation` |
| `ds_installed_apps_json` | JSON list of installed user apps with bundle ID, name, version, icon, sideloaded and Freeside flags |
| `ds_ipa_info_json` | Read name, bundle ID, version, minimum iOS version and icon from an IPA |
| `ds_open_app`, `ds_respring`, `ds_panic` | Open a bundle ID, respring SpringBoard or force a kernel panic |
| `ds_expiry_pref_status`, `ds_last_installed_bundle_id`, `ds_last_install_error` | Profile expiry preference state, last installed bundle ID and last MobileInstallation error description |
| `ds_diag_log`, `ds_log_footprint` | Write a diagnostic line and log memory footprint |

## Diagnostics

### In the app

- Home shows a live log preview; **Logs** shows the full console with **Copy full log** and **Share full log** actions that work in official builds too.
- **Settings → App → Logs** opens the console; its row notes that the full log can be copied or shared.
- `Documents/freeside.log` in Freeside's app container stores diagnostic lines such as preparation results, carrier warnings and install/uninstall results. Copy/Share includes this persistent file with a short version and device header. You can also reach it from **Files → On My iPhone → Freeside** or from Xcode's Devices window.
- **Design preview** is hidden in every build: triple-tap **Developed by enzoreael** under **Settings → About** to open it. Every preview control starts off and the signing switch follows only the pretend state, not your real certificate/profile. It lets you make the next run fail with any **Problem**, pretend signing is set up, pretend the iOS version is unsupported, share a sample IPA, show **Restart Needed**, pretend the phone restarted and turn all preview states off. Debug builds also accept launch arguments such as `-screen signing`, `-screen options:Dune`, `-screen tweaks -used YES`, `-sheet start`, `-popup report` and `-fails profileMismatch` for looking at a state directly.

### Signed profile updater

The remote profile updater caches verified profiles in `Library/Caches/offsets_profiles/`. Its diagnostic launch arguments are:

| Argument | Effect |
| --- | --- |
| `-profilebase <url>` | Use a custom profile service base URL |
| `-profilefallback <url>` | Add a fallback base URL when `-profilebase` is set |
| `-profilettl <seconds>` | Override the cache TTL (default is a random 36–60 hours) |
| `-profileclear` | Clear the cached profile on startup |
| `-profilenetoffline` | Stay offline and use only a valid cached profile |

### Common problems

| Symptom | What to check |
| --- | --- |
| `This iOS version isn't supported` | Freeside supports iOS 27.0.1 – 27.2.1 |
| `This iPhone or iOS version isn't supported yet` | No cached or downloadable signed offset profile exists for this device and build |
| Home says `Restart your iPhone once to finish setup` | Restart the phone once, then open Freeside and tap **Start Device Access** |
| Install or uninstall fails | Make sure Device Access shows **Running** and check the log in **Logs** |
| Freeside stopped working after force-quitting or a reboot | Open Freeside and tap **Start Device Access** again |
| Phone restarted unexpectedly | The engine uses kernel R/W and can panic; also avoid force-closing Freeside during Start Device Access or an install. Reboot completes and you can start again |
| Install exits at Preparing | Fixed in 1.0.0: imported `.p12` identities no longer abort in the signer. Update to the latest `Freeside.ipa` |
| Install fails with “invalid entitlements” / code -7 | Fixed in 1.0.0: the libmis entitlement bypass now locates `application-identifier` dynamically instead of using a single-device offset, so re-signed apps install on iPhone 15 Pro Max and other models too. It is also idempotent, so reopening Freeside in the same boot no longer fails verification after the patch was already applied |
| Install fails: “does not match installed application's application-identifier” | When Freeside sees an app from another team or the App Store beforehand it shows **Update <app>** with **Keep both** underneath. It backs up the app's data, replaces the old copy, and restores the data. If the backup itself fails (for example no free space), free up space and try again, or use **Keep both** / change the Bundle ID in Install options |
| Install fails: `0xe8008015` / “A valid provisioning profile for this executable was not found” | Usually the provisioning profile was made for an older certificate than the one Freeside signs with now (for example Freeside's embedded profile after creating a new certificate). Create or import one profile with the current certificate; Freeside reuses it for other apps with its app-ID bypass. If the profile does match the certificate, it may lack an entitlement the app needs (such as **App Groups**) or have an explicit App ID that does not match the app |
| Apps installed by Freeside show as Sideloaded | Update to the current build: Freeside now recognises its own installs by the injected runtime shim as well as the signing profile, so changing profile or reinstalling Freeside no longer loses the **Freesided** label |
| Widget or extension is blank | Import a provisioning profile with at least one App Group and reinstall the app so the runtime app-group shim can redirect its group container |
| Password autofill or the lock screen names a different app (for example the app the profile was made for) | The selected provisioning profile is an explicit App ID profile for that other app, so iOS lets it sign only with that App ID and resolves App-ID lookups to it. **Use profile App ID** is off by default; turn it on only when the profile's App ID belongs to this app. For a different app import a profile whose App ID matches its Bundle ID (or a wildcard profile), or use **Spoof App ID** so the app at least sees its own ID internally. The app page explains which case applies |
| Added sheet says **Device access isn't running so it starts first** | The main button is now **Start and install** (or update/install again). Tap it and Freeside starts Device Access, then installs the IPA by itself. You can still edit **Install options** or keep it in **Not installed** with **Later** |
| Install sheet asks for signing | Tap **Set Up Signing**, add your certificate and profile, and tap **Done**. The sheet continues to Device Access and the install after signing is Ready |
| Home says **<App> is waiting to be installed** | A restart happened mid-install. Tap **Start and install <App>** to start Device Access and finish it, or **Only start device access** to forget the waiting app |
| A warning icon appears under Install options | Read the line under the Identity card. Turn off **Use profile App ID** if the profile belongs to another app, fix the Bundle ID, or turn off **Spoof App ID** when both IDs already match |
| Uninstall fails | The app stays in the list and a pop-up says what to do. Start Device Access if it is not running, then try again |
| Signing says **Wrong password** or **No certificate came back** | Re-export the certificate and copy its password, or open SideStore/AltStore and sign in before using the import button again |
| Adding an IPA says it will update an installed app | The IPA has the same Bundle ID as an installed app, including one installed from the App Store or with another certificate. Freeside offers **Update** / **Install again**; if iOS cannot upgrade it directly, Freeside keeps its data by backing up the container, replacing the copy, and restoring it. Change **Bundle ID** in Install options to keep both |
| Home says zContainer isn't supported / LiveContainer isn't supported | Freeside needs to be installed directly on the iPhone. Install it with Zeus, SideStore or AltStore instead of running it inside a container; the signing and device access controls are grayed out there |

## Research notes

See [docs/RESEARCH.md](docs/RESEARCH.md) for the iOS 27.0.1 build `24A446`
research behind Freeside, including what worked (data-only kernel R/W,
sandbox escape, runtime shim/interpose details) and what did not
(`fastPathSign`/CoreTrust, split XML/DER entitlements, profile modification,
runtime `cs_blob` and `OSEntitlements` patching, and `gotswap` in
`installd`/`amfid`). It is written so other developers can avoid the dead
ends and reuse the safe parts.

## Limitations and safety

- Freeside relies on a kernel memory R/W engine and private iOS frameworks. It can crash or panic the kernel, especially if interrupted at the wrong moment. Use it on a device you can restore and keep a backup.
- Kernel patches live only in memory for the current boot. There is no persistent jailbreak; the app applies them again each time you tap **Start Device Access**.
- `Panic` intentionally crashes the kernel.
- Freeside-specific system patches currently target iOS 27.0.1 build `24A446` and iOS 27.2.1 build `24B156`. Other iOS builds in the 27.0.1 – 27.2.1 range depend on signed engine profiles and may need updated Freeside patches.
- Installing modified apps is your responsibility. Respect app licenses and terms of service, and only install apps you own or are allowed to use.
- Removing extensions, the Watch app or device restrictions can break app features.
- Freeside does not bundle a tweak injection runtime such as Substrate or ElleKit; only `.dylib` files extracted from `.deb` packages and `.dylib` files you choose are injected.
- The engine's kernel socket carrier is opened only during active work and closed while idle. Avoid force-quitting during **Start Device Access** or an install, and avoid rebooting mid-install.
- Keep the phone unlocked while starting Device Access and installing.

## Privacy

- This repository contains no personal identifiers, certificates, provisioning profiles, private keys, IPAs or device IDs.
- Local signing material lives outside the repository in `.freeside-local` (or `FREESIDE_LOCAL_DIR`). It is embedded only into the built app so the app can re-sign IPAs on-device.
- A built `Freeside.app` contains your signing private key. Do not share your built app or IPA with anyone.
- Freeside fetches signed offset profiles from the lara-f2 profile service (`lara-f2-profiles.pages.dev`, with `lara-f2.pages.dev` as fallback). Requests include only the device model and iOS build in the URL and are verified with an embedded Ed25519 public key.
- Source requests and IPA downloads go only to source URLs you add or links those catalogs point to.
- On launch Freeside makes a read-only request to the GitHub Releases API for `enzoreael/freeside` to check for a newer Freeside version. No device identifiers or personal data are sent; the request only carries the app version in its User-Agent.
- Installed app metadata (name, bundle ID, version, icon) and logs stay on the phone unless you share them.

## Credits

Freeside would not exist without [**lara-f2 / lara-nonce**](https://github.com/Ping-2o/lara-f2), the data-only kernel R/W engine underneath it. Huge thanks to everyone who built and maintains it.

- **enzoreael** — Freeside app, UI and engine integration
- **lara-f2 / lara-nonce** — the data-only kernel R/W engine, ANE F2 plane-ID transport, signed offset profile model and compatibility patches. Maintained by **Ping-2o** ([Ping-2o/lara-f2](https://github.com/Ping-2o/lara-f2)), forked from **rooootdev/lara** ([rooootdev/lara](https://github.com/rooootdev/lara)) with contributions from roooot, wh1te4ever, Duy Tran, AppInstalleriOS, jailbreak.party, lunginspector, Jurre, neon, Skadz, hxhlb, leminlimez, opa334, Alfie CG and 0xjohnny (AGPL-3.0)
- **ios-offsets-db** — [Ping-2o/ios-offsets-db](https://github.com/Ping-2o/ios-offsets-db), the signed per-device / per-build offset profiles served by the lara-f2 profile service
- **Terminus / Revealer team** — compiler-clone transport, templates, profile field semantics and runtime pieces ([Revealer-team/Terminus](https://github.com/Revealer-team/Terminus); GPL-3.0, see `Freeside/Engine/kexploit/NOTICE_Terminus.txt`). Credits include 0xjohnny (ANE exploit), ecc521 (freed-page KASLR resolver), forcequit (RemoteCall), htrowii (ANE research), weezerOSINT, Zword, Alfie CG (`libgrabkernel2`), opa334 (ChOma/XPF/Dopamine), wh1te4ever and Siguza (`libkrw`)
- **Respring method** — @neonmodder123 and @skadz108, via [jailbreak.party](https://jailbreak.party), adapted from lara-f2
- **480 Design** — Solar icon set and UI design reference (CC BY 4.0)
- **zsign** by zhlynn (MIT) — IPA signing, with Freeside's wrapper and patch in `ThirdParty/zsign/`
- **OpenSSL 3.5.0** (Apache-2.0) — bundled static libraries
- **libxpf** by Lars Fröder (MIT) and **libgrabkernel2** by Alfie CG (MIT)
- **libarchive** — reading IPA and `.deb` archives
- Apple's `MobileInstallation`, `InstalledContentLibrary` and LaunchServices interfaces are used for installation, uninstallation and reading the installed app list

Freeside is not made, sponsored or approved by Apple, and is not affiliated with the lara-f2, lara-nonce or Terminus projects beyond building on their open-source work.

## License

Freeside is licensed under the **GNU Affero General Public License v3.0**. See [`LICENSE`](LICENSE).

Third-party components keep their own licenses. See `ThirdParty/licenses/`, `Freeside/Engine/kexploit/LICENSE_Terminus.txt` and `Freeside/Engine/kexploit/NOTICE_Terminus.txt`.

---

<p align="center">
  <sub>Made by <strong>enzoreael</strong> · Powered by <a href="https://github.com/Ping-2o/lara-f2">lara-f2 / lara-nonce</a> · Not made or approved by Apple</sub>
</p>
