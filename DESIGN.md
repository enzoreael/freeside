# Freeside: design notes

Freeside installs and manages sideloaded apps on iPhone. The SwiftUI shell is
in `Freeside/`; real device work stays behind `DeviceService` and the engine in
`Freeside/Engine/`. This file describes the rules the redesigned workflow
follows in the real app.

## Direction

Simple first. Show what matters and nothing else.

- Black page, flat cards, system font. Liquid Glass for what floats (bars, buttons, search, the banner on
  Home) and for two cards under a gradient: the status on Home and the facts on an app's page. No more
  than that. Sheets are dark tinted glass, and what lies on them is a pane with a rim (`pane(in:)`), never glass again. Use the system's own bars,
  sheets, buttons, switches and search before drawing anything.
- The hero on Home stays short: swallow and name on one line, centered, on a
  full-width band in the logo's steel gradient. That band and the app icon are
  the only places with that gradient. No photos.
- The log stands on the black page without glass, on Home and on its own page.
  Older lines fade into the black. Scrolled content always fades out before it
  reaches a bar or the clock (`fadesIntoPage`), so no edge cuts it.
- One accent, `Palette.steel`, for checks and controls. `good` means running or
  active, `warn` needs attention, `fail` failed or cannot be taken back.
- The top of an app's page is a cover (`Cover`): a mesh lit like our steel, in the
  colors of that app's icon, with the swallow barely visible, fading into black.
  Black and white icons get gray. It scrolls away with the page.
- Every scrolled page has the same soft blur at the top (`blursAtTop` in
  `TopBlur.swift`), strongest behind the clock and gone just below the bar, with
  the page's name in the middle. The system's scroll edge effect stays off,
  because on some iOS versions it is a hard strip with a line. Pages without a
  large title use `titleOnScroll`, which brings the blur along.
- The buttons in Apps belong to the top of the page. While it scrolls only the name
  stays in the bar.
- No icon is ever blank. An app without a picture gets its first letter on
  steel (`Artwork`, always pass `name`).
- Rows start with a quiet icon. Icons are Solar Bold, the set Stellar uses. Apart from the system's glass
  bars, nothing stands behind an icon.
- Apps stand one per card: picture, name, bundle ID. Everything else is a
  plain row. A button only stands where something needs doing.
- A page with nothing in it shows one icon in the middle, a short title, one
  line, and a button if there is something to do. That is `Nothing` in
  `Components.swift`.
- Text sounds like a person talking. Short phrases, no commas, no period at the
  end, no technical or strict tone.
- No divider lines, and no card inside a card.
- An error says what happened and the way out in one sentence, and its button leads there.
  All of them are in `App/Problem.swift`. Technical text belongs in the log.
- Ask for what is missing before the first step, never after a failure. A button never stops at what is missing:
  **Start and install**, **Start and update** and **Start and uninstall** start Device Access first and then go on by
  themselves. No grayed-out buttons and no warning line just because access is off.
- If a restart gets in the way, save the waiting app and job. Home offers **Start and install <App>** with the app icon,
  and **Only start device access** forgets it.
- Whatever deletes something or restarts the iPhone asks first. The one exception is the red button
  behind a swiped card, because swiping and tapping are two steps already.
- The large title of a tab glides to the middle of the bar with the finger (`GlidingTitle`).
- A sheet about an app or a source has its picture at the top left, the title next to it, then one line and the bundle ID.
  A short question without a picture stands in the middle. `SheetHeader` does both. Then at most one box, then the buttons.
- Nothing on a sheet appears or disappears while the keyboard is open. Passwords use one `PasswordField` that only
  switches hidden/shown (never swap `SecureField` and `TextField`), sheet glass uses `KeepsStill` so taps do not stretch it,
  and Add a source keeps its suggestions visible and puts errors in the header line (`SheetHeader.isProblem`).
- Progress: around the icon of an app the outline draws itself (`RunEmblem`). For the iPhone itself a fine line grows from
  the middle of the sheet's upper edge down both sides and fades out before the lower corners (`SheetEdge`). The steps stand
  below, each with a check, spinner or error; the last is Done or Ready. `Pace` creeps and catches up softly, so nothing
  that runs ever stands still or jumps.
- No system alerts. Questions and problems are a `Popup`, explanations an `InfoSheet`. The button
  says what it does, and it is red only when something is lost.
- Whatever can be changed has a visible way back right next to it (the solid undo icon). Whatever is deleted without asking
  can be taken back for a few seconds (`undoBar`). Next to a button that does something big, a line says in plain words what
  will happen.
- **Never show when a profile or an app expires.** Expiry dates stay out of Settings and app pages; only install failures
  about an expired certificate or profile speak of it.
- No button that does nothing. Leave it out or say what is missing.
- Screenshots and long descriptions only where people decide, which is in Sources.
- Apps and sources open with the same cover (`CoverPage`). What people look for first stands
  side by side right under the buttons (`QuickFacts`).
- Search is our own field (`SearchBar`) and scrolls away with the page.
- Sources are never empty on a new phone. The rules for what may come along are in `Starters.swift`.

## Files

| Path | Contents |
| --- | --- |
| `Freeside/App/FreesideApp.swift` | Tabs, sheet routing, launch and scene lifecycle, share and signing callbacks |
| `Freeside/AppleID/` | Apple ID sign-in, Anisette, SRP, developer portal, profiles, certificate CSR/join and PKCS#12 writer |
| `Freeside/App/AppLibrary.swift` | Installed, saved, pending update and archived IPA state, remembered install options, real device reload |
| `Freeside/App/Device.swift` | Device access, profile and compatibility status, two-strike access failure |
| `Freeside/App/DeviceService.swift` | Engine wrapper: prepare, install, uninstall, apps, IPA info, open, respring, panic, lifecycle |
| `Freeside/App/Problem.swift` | Every error in plain words with its way out, engine error mapping, and what is needed before an install |
| `Freeside/App/LogStore.swift` | Live engine console, persistent `freeside.log`, full-log export header with version, iOS and profile |
| `Freeside/App/SampleData.swift` | App/options models used by the real app, plus preview-only sample apps and logs |
| `Freeside/App/TweakFiles.swift` | Saved tweaks in Documents/Tweaks: add, list, size, move aside and undo delete |
| `Freeside/Sources/` | Source model, AltStore reader with screenshots and release metadata, starter sources, saved catalogs |
| `Freeside/DesignSystem/` | Colors, type, steel gradient, swallow, rows, flat cards, glass sheets, pop-ups, info sheets, app details, progress sheets, blur and picture loader |
| `Freeside/Screens/` | Home, Apps, Sources, Signing, Account, Settings, Logs, Tweaks, app and options pages, and add/install/verify/update/certificate sheets |
| `Freeside/Engine/` | Local service engine and signed offset profile fallback |

## Library flow

1. An IPA is shared to Freeside, or picked with the plus in Apps. Freeside reads
   its name, bundle ID, version, build, minimum iOS and icon, adds it to the
   library, and the sheet checks the installed copy: a newer version offers
   **Update** with both versions side by side, the same version offers **Install
   again**, an older version offers **Go back**, and a new app offers **Install**.
   **Install options** and **Later** stay underneath, and options from last time
   are named there.
2. Every app opens a page (`AppPage`) with its info and look. Apps opened from a
   source show screenshots, tagline, full description, release notes, date and
   needed iOS (`AppDetails`); installed apps stay short. A source app can be
   added to the library, which opens the install sheet directly.
3. Install options (`OptionsPage`, `InstallOptions`) change the name, icon,
   bundle ID, version, tweaks, Use profile App ID, Spoof App ID, extensions, Watch
   app, Files sharing, older iOS and device restrictions. Empty fields keep what
   the app came with. Options are remembered per original IPA Bundle ID, so
   updates and Install again reuse them. All profiles (imported or created with
   the optional Apple ID account) are kept and matched to an app by its Bundle
   ID (exact, free-team suffix, then wildcard); Freeside's/imported default
   profile is the fallback even when Apple-ID-created per-app profiles exist.
   **Use profile App ID** is off by default; when it is on the app and its
   extensions use the matching profile's explicit App ID, and when it is off the
   app's own Bundle ID is kept. Turning it on selects an App ID already on the
   Apple ID and fetches its profile directly instead of showing the create intro.
   Installing with it off never needs an Apple
   ID; free Apple accounts allow 10 new App IDs per rolling 7 days and reusing
   an existing App ID costs no slot. Installed apps
   reach options from the button next to **Uninstall** at the bottom of the page
   (`AppPage.manage`). Changing the Bundle ID or profile App ID of an installed
   app offers **Update current one** (replace the old app and carry its data to
   the new Bundle ID) or **Install a second one**. When an update is waiting and
   the Bundle ID stays the same,
   the button says **Update** (`OptionsPage.isUpdate`) and the newer IPA and chosen
   options go in together (`AppLibrary.sourceForInstall`). The Bundle ID row and value are blue.
   The note under the Identity card keeps its height and never moves the page: it
   says which ID the app gets, or shows the warning icon and why there is a
   problem. Each field has a way back, and a line by the Install button says
   whether this install adds a second app, shows open changes, or waits for a
   missing tweak. Engine work is told about the options through `DeviceService`.
   Tweaks live in `TweakFiles` under Documents/Tweaks and are passed in list order.
4. Installing runs through `Need.first(for:)` first: container, unsupported iOS,
   signing, a pending restart and Device Access are handled before the run starts,
   then the install continues by itself. Once the user tapped install, missing
   access starts without asking again (`Sheet.run(..., isSure: true)`,
   `InstallSheet.go`). The added sheet's main button becomes **Start and install**
   with the quiet line **Device access isn't running so it starts first**; without
   a certificate it shows **Set Up Signing** and continues after signing. A run
   shows the four steps (five with tweaks) with a moving marker and the outline
   around the icon; the done line names the tweak that went in. Installed app
   pages show the real Bundle ID, Signed App ID, team, embedded profile, build and
   minimum iOS when the engine reports them. `installedOptions` and
   `installedBundle` are saved only when an install worked; until then the app
   page and Tweaks page show that changes wait for install.
5. `AppLibrary` keeps an installed app's IPA privately while it is on the phone.
   Uninstalling a Freeside-installed app puts the IPA back under **Not installed**
   and shows a **Show** undo bar; deleting a saved IPA or removing a source can be
   undone for six seconds too. Without Device Access, uninstall opens
   `Sheet.uninstall`: **Uninstall <App>?**, the quiet line, and a red
   **Start and uninstall**. A failed uninstall leaves the app in the list and
   shows a `Popup`.
6. **Settings → App → Tweaks** lists saved tweaks with the apps that use them and
   whether each is really in the installed copy (`hasInstalled`). **Add to app**
   opens the app picker, adds the tweak to its options and opens Install options
   with a confirmation bar.
7. An update shows on the card, in Updates and on the app's page under What's
   new. Source catalogs are checked by bundle ID, or through remembered options
   when Use profile App ID changed the installed Bundle ID. **Update all** keeps
   going when one app fails and names it at the end.

## States

- Device access status shows **Running** / **Not Running** / **Starting** /
  **Failed**. Starting device access does not run automatically on launch; the
  user taps **Start Device Access**.
- The button under the status card on Home follows that status: white Start Device
  Access, green Ready, orange Restart iPhone, blue Set Up Signing, or Try Again after a failure.
  When an app is waiting after a restart it says **Start and install <App>** with
  the app picture before the name, the banner says **<App> is waiting to be
  installed/updated**, and **Only start device access** stands below it.
  Messages stand in one small banner above the status card and nowhere else on
  Home. There is none when all is well. Under the button stand two utilities:
  Respring, and Panic in red, which asks first. Both call the real `DeviceService`
  and write to the log. Respring uses the lara-f2 WebKit method. Installing and adding sources live in their tabs.
- Compatibility shows the current iOS version in green or red. When it is red the
  banner says it isn't supported, and Start Device Access is gone from Home and
  Settings.
- Apps installed by Freeside show a green swallow and **Freesided** with the
  bundle ID. Other sideloaded apps show the blue install icon and **Sideloaded**.
  Detection uses the injected `libfreesidegroups.dylib` shim first and the profile
  UUID as fallback, so changing profile or reinstalling Freeside keeps the label.
  Apps that need device access carry an orange note while it is not running.
  `sideloaded`, `freesideInstalled` and `signedAppID` come from the real engine.
- Saved apps can be deleted. Freeside itself can be neither uninstalled nor deleted.
- Profile shows Active, Restart Needed, Not Active, Checking or Failed.
- All progress sheets use `RunView` with a `RunPlan` and a real async operation.
  While running it shows the steps, the moving marker and the outline; each has
  running, success and a failed state with the mapped `Problem`, its fix button,
  Try again and Copy log. `RunPlan.next` keeps the sheet in place for a moment
  after Device Access is ready, says what comes next, and starts it without a
  button. Engine text goes to the log, never to the title or line.
- Waiting jobs persist in `AppLibrary.waiting` across a phone restart; `finish`
  clears it when the install works and deleting or uninstalling the app clears it
  too. A fresh install from a source is added to the library before the restart.
- Signing (`SigningIdentityPage`) has a real certificate password check
  (`SecPKCS12Import`). A SideStore/AltStore callback without a certificate shows
  **No certificate came back**, a wrong password shows **Wrong password**, and
  problems open as `Popup`s on the page. `CertificateCard` opens the single
  `CertificateSheet` for creating a certificate with Apple ID, adding a
  `.p12`/PEM pair, or showing the password and saving a copy (the password text
  supports long-press selection and a **Copy Password** context menu); the same card is
  on Account. If Apple has no room for another certificate the sheet lists them
  and revokes only the chosen one. Added files are checked for password, key
  match and expiry before saving, and a failed save keeps the old certificate.
- Debug builds have DirectScreen launch arguments (`-screen signing`,
  `-screen app:Ridge`, `-screen options:Dune`, `-sheet start`,
  `-fails profileMismatch`, and so on).
- Installed app pages have an Info card and an Identity card. Signed as only shows
  when it differs from the bundle ID, with a note about what may not work. The
  third quick fact for an installed app is Added, never expiry.
- Settings has Help with Logs and Report a problem. Report a problem copies the
  full log and opens a new GitHub issue after a `Popup` says GitHub is public.
- **Engine lifecycle:** `DeviceService.prepare` never calls `ds_run` again while
  `ds_is_ready()` is true and never calls `ds_fini` after a successful start when
  a compatibility patch fails. `ds_prepare_all` treats missing `amfid`/`installd`
  on iOS 27 as pending (retried before installs), and `forcePanic` brings the
  engine up first if the app process no longer has kernel R/W.
- **Clean logs:** sign-in traces and iPhone ID startup lines are not logged;
  `LogStore.isNoise` also hides them from older copied logs.
- **Design preview** lives behind a triple-tap on **Developed by enzoreael** in
  Settings → About, in every build. A single tap still opens GitHub after a short
  pause so the first tap of a triple tap does not leave the page.
- Debug builds add DirectPopup launch arguments (`-popup report`, `password`,
  `remove:Ridge`, `source`, `restart`, `panic`, `clear`) and `-screen tweaks`.
- Logs Copy/Share exports the real full log from this and earlier launches with a
  Freeside version, iOS build, device model and signing profile App ID header.
- Options are remembered per original IPA Bundle ID; pending updates are keyed by
  installed Bundle ID. Profiles live in Documents/SigningProfiles, are refreshed
  on `.signingProfilesChanged` and `.signingIdentityChanged`, and are matched to
  each app automatically by App ID; only profiles valid for the current
  certificate are shown. The active Documents profile and embedded profile remain
  fallbacks. Installing passes the matched profile path to the engine per run,
  then restores the active one.
- **Apple ID account** (optional): the account card at the top of Settings opens
  `AccountPage`. `Freeside/AppleID/` implements SRP sign-in, 2FA, Anisette server
  rotation, teams, devices, App IDs and profile creation with Apple's developer
  portal; `SigningProfiles` saves new profiles and auto-matches them. The UDID
  is read from MobileGestalt (`DeviceIdentity.known`) when iOS allows it, then
  from a pairing file in Documents, or a single-device embedded profile. On
  iOS 27 MobileGestalt returns nil, so Freeside creates the pairing file itself:
  `Pairing`/`PairingHost` announce `_remotepairing-pairable-host._tcp`, the user
  taps **Pair with Freeside** in Settings → Privacy & Security → Developer Mode
  and types the six-digit code, and `Documents/pairingFile.plist` is saved with
  the UDID. `PairingSteps` is the shared pairing screen shown after Apple ID sign-in
  when the phone is unknown, and `AccountPage` has the pairing-file row. Below
  iOS 27 only picking an existing pairing file is offered. Installing and updating
  never need pairing. Session/device identity stay in Keychain; password and
  codes are never saved or logged. Free-account App ID limit is shown in plain
  words; reusing an App ID is free.
- **Updates across signing identities:** `TakenID` is shown before an install when
  the installed app has the same Bundle ID but was signed by another team or came
  from the App Store (`AppItem.isFromElsewhere`, `AppLibrary.blocker`). It offers
  **Update <app>** (engine backs up data, replaces the old copy, restores the data
  and rolls back if needed) and **Keep both** (`AppLibrary.asSecond`, giving the
  new copy `<bundle>.2` and its own name). `InstallView` adds a **Removing the old
  one** step when replacing. Info.plist keys needed for pairing are added by
  `scripts/build_unsigned_ipa.sh`: `NSBonjourServices`, `NSLocalNetworkUsageDescription`
  and `UIBackgroundModes` (`audio`, for the silent audio keeping the pairing listener alive).
- The offline build keeps the design-agent workflow in the real app without
  putting any exploit, engine or signing code in the prototype project.

## Platform notes

- Targets iOS 26.0 and runs on the supported iOS 27 range through the local engine.
- iPhone portrait and dark only.
- The blur at the top uses Core Animation's private `variableBlur` filter. That is
  fine for sideloading but not allowed on the App Store.
- Solar icons are by 480 Design under CC BY 4.0. Settings credits them under
  About, so keep that line.
- The swallow is the Freeside mark; keep it clear of existing trademarks.

- **Design preview controls** start off every time the page opens, and the
  signing switch is bound to `SigningIdentityStatus.pretendsReady` rather than
  your real signing status. A **Turn all preview states off** row resets the
  switches explicitly.

- **Sideload shim (round 36):** `ThirdParty/groupshim/FSGroupShim.m` now also
  creates fake app-group containers under Documents/FakeGroupContainers when
  the profile has no App Group entitlement, and redirects `SecItem*` access
  groups to the allowed keychain group. This fixes re-signed apps (Spotify
  tested) that rely on their original keychain group or App Group. The
  **Spoof App ID** option still controls the in-process `application-identifier`
  spoof.
