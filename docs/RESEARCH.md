# Research notes

This document collects the iOS 27.0.1 (build 24A446) research done while
building Freeside, including routes that failed. Negative results are kept
because they save other developers time and show where the current
security boundary actually is on this firmware.

No device identifiers, team identifiers, certificates, provisioning
profiles or signing keys are included here.

## Working foundations

Several data-only techniques proved reliable and are used by Freeside's
engine or by the lara-f2 / lara-nonce base it builds on.

- **Data-only kernel read/write.** The ANE F2 transport leaks page-table
  state and gives read/write primitives without patching kernel text. Boot
  slides are re-derived per boot and checked against a signed per-device,
  per-build offset profile. The carrier socket is suspended while idle and
  reopened only around short operations, so a killed app does not leave a
  live kernel carrier behind.
- **Sandbox escape (SBX option B).** A single-node sandbox-extension relink
  in the current process's credential label gives the app filesystem access
  to locations the sandbox normally blocks. The escape is verified by
  opening a path that the sandbox denies outside the escape and is used for
  the file work needed around signing and installation. It is data-only; do
  not use `sbx_remove_sandbox_proc` or mutate the process's `ucred`.
- **Robust daemon lookup after long uptime.** Process discovery normally walks
  the `allproc` list with `ds_kread`. After a long-running session, a restarted
  daemon such as `installd` can sit past an unhealthy list entry, and unchecked
  name reads can silently return zeroes, making the walk miss it; Freeside then
  failed the install immediately with code `-30` (`installd not found`). Freeside
  now reads `p_name` with checked reads and retries, and falls back to scanning
  the kernel PID hash table (`socket_pid_hash_descriptor`) to find the daemon
  without relying on the linked list.
- **Installation SPI redirection.** Installd's SPI entitlement checks can be
  redirected for the duration of Freeside's own install and uninstall calls
  and restored right afterwards. Keeping the window narrow leaves normal
  iOS installation paths untouched.
- **Free-profile tracker and expiry patches.** Installd's
  `MIFreeProfileValidatedAppTracker` builds its list of free-profile apps from
  the `com.apple.installd.validatedByFreeProfile` xattr on installed `.app`
  bundles (via `MIFileManager`'s insecure cached bundle lookup) and loads that
  list lazily; an uninstall invalidates the cache. Freeside handles both
  states:
  - When the cached set exists, `ds_free_bypass` lowers its `used` count from
    3 to 2 so the limit check in
    `_onQueue_addReferenceForApplicationIdentifier:bundle:error:` passes.
  - When the cache is empty (for example right after an uninstall or a
    reboot), Freeside hides free-profile identifiers from installed bundles
    until at most two distinct validated identifiers remain for installd's
    lazy discovery, then restores the xattrs after the install. Removing the
    xattr from another app's bundle requires more than the sandbox escape:
    `removexattr` still fails with `EPERM` when the bundle directory has
    restrictive APFS flags or mode bits. Freeside therefore temporarily edits
    the bundle's APFS fsnode through the kernel R/W engine — owner to mobile,
    mode `0755`, and clears `UF_IMMUTABLE`/`SF_IMMUTABLE`/`UF_APPEND`/
    `SF_APPEND`/`UF_DATAVAULT`/`SF_RESTRICTED`, `internal_flags` and
    `ino_flags_ext` — removes the xattr (with a sandbox path-token fallback if
    still denied), and restores the original fsnode metadata immediately. The
    process credentials are never touched. A failed app is skipped and the
    loop continues to other identifiers, so four or more sideloaded apps are
    handled as well. The same metadata prepare/restore path is used when the
    xattr is put back after the install.
  - Do not patch installd's executable code: iOS 27's TXM kills installd with
    a codesigning `Invalid Page` fault as soon as a modified text page runs
    (and the modified shared-cache page keeps crashing installd after a
    restart until the phone reboots). Do not mutate `ucred` uid fields or the
    `l_sandbox` pointer either; both panicked the kernel on iOS 27.
  - The expiry preference is written for every profile UUID Freeside might
    use.
- **Runtime app-group and App ID shim.** A dylib injected into target apps
  and their extensions can redirect app-group containers and
  `UserDefaults` suites to the app group granted by the provisioning
  profile. Two implementation details matter:
  - Build the shim as a universal **arm64 + arm64e** dylib. An arm64-only
    dylib fails to load into an arm64e target app.
  - In a dyld `__DATA,__interpose` replacement, do not look up the original
    function with `dlsym(RTLD_NEXT, ...)` or with `dlsym` on a `dlopen`
    handle: dyld returns the replacement itself and the process recurses
    until its stack overflows. Call the original through the `replacee`
    field of the interpose pair instead.
- **In-process App ID spoofing.** Extending that shim to interpose
  `SecTaskCopyValueForEntitlement` and `SecTaskCopyValuesForEntitlements`
  lets an app see `TEAM.<bundle id>` as its own `application-identifier`
  without changing its code signature. This affects checks made inside the
  app process only; system daemons still read the signed App ID from the
  audit token. It is exposed as the optional **Spoof App ID** install
  option.
- **Richer sideload shim (round 36).** After inspecting Sideloadly's
  `SideloadSpoofer-08.dylib` (closed source, arm64-only, links
  CydiaSubstrate), the open-source `thirdParty/groupshim/FSGroupShim.m` was
  extended with the same mechanisms without needing a substrate:
  - App-group containers always resolve: to the real app group when the
    profile has `com.apple.security.application-groups`, otherwise to a
    stable per-group folder under `Documents/FakeGroupContainers` (with
    `Library/Caches` and `Library/Preferences`). Free personal-team profiles
    grant no app groups, so the old shim was effectively a no-op there.
  - `SecItemAdd`, `SecItemCopyMatching`, `SecItemUpdate` and `SecItemDelete`
    have any `kSecAttrAccessGroup` rewritten to the app's allowed keychain
    group (discovered with a dummy keychain item, with an entitlement
    fallback). Common third-party keychain wrappers' `accessGroup` getters
    are redirected too. This is what fixes apps such as Spotify that use
    their original team's keychain group after re-signing.
  - `application-identifier` spoofing remains controlled by the
    **Spoof App ID** marker in each injected copy of the shim.
- **Free-team explicit profiles can still look native.** A free personal
  team usually gets an explicit App ID with a team suffix on the profile
  App ID. Setting the app's Bundle ID to that explicit App ID value makes
  Bundle ID and Signed App ID agree, so system lookups such as Now Playing
  and password autofill resolve to the app. It is exposed as the optional
  **Use profile App ID** install option, with a red warning when the
  selected profile belongs to an unrelated App ID.

The lara-f2 project's own `docs/POST_EXPLOIT_SBX_VFS.md` and
`docs/EXPLOITATION.md` contain deeper notes on the SBX/VFS and RemoteCall
paths that predate Freeside.

## Routes that did not work on 24A446

### CoreTrust CMS SignerInfo bug (`fastPathSign`)

The historical TrollStore fast-path signing trick relies on a CoreTrust CMS
SignerInfo parsing bug to make a fake signature pass. The TrollStore27 fork
has the same `fastPathSign` source as upstream; its fork changes are build
prefix strings (for example 24A–24Z ranges), not new exploit logic.

On 24A446 the fake-signed package is rejected at every layer:

- `MobileInstallation` / `libmis` rejects the app with `0xe8008001` and logs
  `unrecognized status -67045 from codesigning library` (invalid or
  unsupported signature format).
- `libmis` rejects the app or executable directly under every option set
  tried, including `ValidateSignatureOnly`, `UnauthoritativeLaunch` and
  `SkipProfileIdentifierPolicy`.
- Kernel AMFI rejects a fake-signed dylib at `dlopen` with `errno=85` and
  `code signature invalid`. A same-team development-signed dylib in the same
  directory loads and runs normally, which isolates the failure to the
  signature rather than the sandbox.

Do not revive this route on 24A446 without a new CoreTrust or AMFI bug.

### Split XML / DER entitlements

A signature can carry XML and DER entitlement blobs. Placing the real App ID
in the XML blob and the profile App ID in the DER blob allowed the app to
launch, but `SecTaskCopyValueForEntitlement` and `csops` returned the
DER/profile App ID. Reversing the split fails MI/AMFI validation. Modern
iOS reads the DER entitlements for real identity decisions, so this does not
give a real App ID.

### Modifying the provisioning profile

Changing even only `application-identifier` inside the signed CMS profile
breaks the CMS digest. On launch the kernel re-evaluates the profile with
CoreTrust and fails; the observed failure is
`AMFI: failed to evaluate provisioning profile: 458754`
(`AMFIProfiles.cpp`), followed by a fatal kernel panic. Caching or poisoning
the profile was investigated as a way around this and is also dead: the
profile still has to pass CoreTrust's digest check.

### Runtime patching of the in-kernel `cs_blob`

The `cs_blob` DER entitlements and CodeDirectory hashes are covered by the
signature and are TXM-locked read-only. Attempting to write the signature
blob from kernel R/W caused a kernel data abort/panic. This rules out
"launch with the profile App ID, then rewrite the App ID in the kernel"
strategies. Do not write `__TEXT`, `__TEXT_EXEC`, `__DATA_CONST`, `cs_blob`
storage or other read-only kernel memory.

### Kernel `OSEntitlements` object

The live entitlement set referenced from `cs_blob + 0xd0` is an
`OSEntitlements` object allocated from `ZONE_ID_AMFI_OSENTITLEMENTS`. XNU
places that zone in the read-only zone range; the zone copy helper routes
writes through `pmap_ro_zone_memcpy` and `cs_blob` itself is read-only.
Read-only probing showed the storage is object records with typed value
pointers, not a mutable string table. Editing it is not a viable data-only
path.

### `gotswap` / libmis option globals in `installd` and `amfid`

Redirecting libmis global option pointers through a shared-cache slot swap
made the cache inconsistent across processes. `amfid` began denying
`fcntl(48, ...)` (`system-fcntl`), which blocked every development-signed
app launch until a clean reboot. Do not reuse `gotswap` on `amfid` or
`installd`.

### Other rejected approaches

- `amfiunsbx` and `sbx_remove_sandbox_proc`: rejected. Use the
  data-only SBX extension path instead.
- Mutating the process's own `ucred` or patching userland executable text:
  rejected. Userland text is covered by TXM and patching it terminates the
  process.
- `posix_spawn` from the app sandbox: blocked with `EPERM` for every binary
  tested (including Freeside's own executable), so exec-spawn tests cannot
  isolate AMFI. Use `dlopen` of a copied dylib instead.

## Profile identity boundary

For a development-signed app, `MobileInstallation`, AMFI and SecTask all
enforce that `application-identifier` is allowed by the embedded
provisioning profile. With an explicit App ID profile, iOS accepts only that
profile's App ID. With a wildcard (`TEAM.*`) profile, the signer can use the
real `TEAM.<bundle id>`. The profile subset check is done by AMFI again at
every launch, so it cannot be avoided by changing only entitlements or only
one of the XML/DER blobs.

The practical options for a genuine App ID are therefore:

1. Import a profile whose App ID matches the app's Bundle ID (or a wildcard
   profile on a paid account).
2. Use **Use profile App ID** so the Bundle ID matches the explicit free-team
   profile App ID and the system finds the app under a consistent identity.
3. Use **Spoof App ID** when only app-internal identity checks need to see
   `TEAM.<bundle id>`.


## UDID boundary (iOS 27)

`MGCopyAnswer("UniqueDeviceID")` returns nil to a sandbox-escaped app, and
reading the MobileGestalt cache does not help: `CacheExtra` does not carry
`UniqueDeviceID` unless something already queried it, and the per-container
metadata plist is root-owned (`uid=0`, mode 0600) so an app running as
`mobile` cannot read the bundle identifier from it. `IODeviceTree:/chosen` and
`IOPlatformExpertDevice` expose the chip ID and platform UUID but not the
UDID. For profile creation Freeside therefore falls back to a pairing file's
`UDID` field placed in Documents (or a single-device embedded profile).
Normal installs, updates, signing and certificate import do not need the
UDID at all.

## Replacing an app whose signing identity changed

`MobileInstallation` rejects a direct upgrade when the new signed app's
`application-identifier` differs from the installed app's. Freeside keeps
user data in that case without bypassing the check: it finds the app's data
container by bundle-ID-named files under `Library` (container metadata is
root-owned), copies Documents and Library (skipping `Library/Caches`), keeps
a copy of the old `.app`, uninstalls the old copy, installs the new signed
copy, and restores the data into the new container found as the fresh UUID
created during the install. If the retry or restore fails it reinstalls the
old `.app`, restores its data, and leaves the backup under
`Documents/ReplaceBackup` if rollback also fails. Verified on an iPhone 13
Pro with a test app while forcing the identity-change path.


## On-device pairing (iOS 27)

Since iOS 27 an iPhone advertises a pairable host when Developer Mode is on
(Settings → Privacy & Security → Developer Mode → Pair with Freeside). Freeside
implements the remote-pairing conversation in Swift (`Freeside/Pairing/`):
Bonjour service `_remotepairing-pairable-host._tcp`, SRP proof of the six-digit
code, TLV/OPACK messages and SipHash authentication, written after `idevice`
(MIT) and using only Apple frameworks. Only connections from the iPhone itself
are answered, each code works once, and five wrong tries or five minutes end
the attempt. The saved `Documents/pairingFile.plist` carries the UDID Apple
needs for profile creation and uses the same `private_key`/`public_key`/
`identifier`/`alt_irk` shape as other pairing files. The listener needs
`NSBonjourServices` and `NSLocalNetworkUsageDescription`; `UIBackgroundModes`
with `audio` keeps the process alive while Settings is in front. Below iOS 27
only importing an existing pairing file works.

## Apple sign-in identity rotation (January 2027)

On 1 January 2027 Apple began rejecting the anisette serial
`X-Apple-I-SRL-NO: C02000000000` with error `-20970` before checking the
password. Every client sharing that serial failed. Freeside now uses
`C02000010000`, migrates saved identities to the new serial once and
re-provisions them, and sends the current macOS client identity
(`MacBookPro17,1`, `Mac OS X;27.2.1;26B131`, `com.apple.akd/1.0`,
`akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0`) plus `capp: Xcode` in `cpd`,
matching the iLoader 2.4.9 / isideload 1.0.4 fix.

## Certificate creation and export (1.0.1)

`CertificateSheet` is the single sheet for creating, adding, showing and saving
the signing certificate from both Signing and Account. Creating a certificate
runs `AppleAccount.makeCertificate` → `AppleIDService.makeCertificate`
(`Freeside/AppleID/`):
`CertificateRequest` makes an RSA 2048 key and PKCS#10 CSR on the iPhone,
`DeveloperPortal.add` submits it (`ios/submitDevelopmentCSR.action`) and polls
the team certificate list for the certificate whose public key matches the
request. The sheet then joins the certificate and key with `PKCS12.make`
(Triple DES + SHA-1, read by iOS, OpenSSL and LibreSSL), verifies the result
with `SecPKCS12Import`, and saves `Documents/signing.p12` and
`Documents/signing_p12_password` through the transactional
`SigningIdentityImport.saveP12`. A saved certificate is used right away and
the sheet shows its password and offers **Save a copy** through the system
file exporter.

When Apple reports no room for another certificate (`3250` with a limit
message or `7460`), the sheet lists the certificates already on the account
and lets the person choose exactly which one to revoke before creating the
new one; Freeside never revokes one by itself. `DeveloperCertificate` keeps
Apple's `machineName` so the list is readable. `SigningProfileCatalog` /
`SigningProfiles` only keep profiles that match the current certificate, so a
profile for the old certificate is not reused after creating a new one.

Adding a file accepts `.p12` or PEM certificate and key files (together or one
after the other), detected by content rather than extension. `CertificateFile`
parses DER/PEM certificate, PKCS#1 or PKCS#8 key, and `.p12`; the password, key
match and expiry are checked with `SigningCertificate.open`, `belongs` and
`hasExpired` before `saveP12` replaces anything. If saving fails, the old
`.p12` and its password are restored. A `.p12` that does not open now shows
**Add it again** in Signing instead of a false **Added**.

## Clearing app data and keychain login

Freeside's **Clear all data** stops the app and its extensions, empties the
data container, extension containers and remembered app-group containers,
and removes the shared-team keychain items whose service or account names
identify the app. Some apps also keep login credentials in an exclusive
keychain group such as `TEAM.<bundle>.extension-credentials`; another app is
not entitled to delete those items. Clear all data therefore writes a hidden
`.freeside_clear_keychain` request in the app's Documents folder. On the next
launch, before `main()`, the injected shim reads its own private keychain
group, collects credential blobs, removes matching saved-account copies from
the shared keychain group, and then deletes its private-group items. The
request file is removed after it is handled.
