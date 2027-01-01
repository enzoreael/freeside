# Build script

`build.sh` builds `Freeside.app` and embeds the signing material the app uses
for on-device re-signing. Signing material is never stored in this repository.
The repository's default bundle ID is `com.freeside.app`; `BUNDLE_ID` in
`config.env` overrides it for your own signing profile.

By default the script reads from `../.freeside-local` (outside the repo).
Set `FREESIDE_LOCAL_DIR` to use another directory.

## Required files in the local signing directory

| File | Purpose |
| --- | --- |
| `config.env` | `BUNDLE_ID`, `TEAM_ID` and `SIGN_IDENTITY` |
| `profile.mobileprovision` | Apple Development provisioning profile for `BUNDLE_ID` |
| `entitlements.plist` | Entitlements matching that profile (application-identifier, team, keychain-access-groups, get-task-allow, and at least one `com.apple.security.application-groups` entry if the profile grants App Groups) |
| `signing_cert.pem` | Apple Development certificate in PEM form |
| `signing_key.pem` | Matching private key in PEM form |

Example `config.env`:

```sh
BUNDLE_ID=com.example.freeside
TEAM_ID=ABCDE12345
SIGN_IDENTITY="Apple Development: you@example.com (XXXXXXXXXX)"
```

## Run

```sh
./scripts/build.sh
```

The signed app is written to:

```
build/DerivedData/Build/Products/Release-iphoneos/Freeside.app
```

Install it on a connected device with Xcode or:

```sh
xcrun devicectl device install app --device <device-id> \
  build/DerivedData/Build/Products/Release-iphoneos/Freeside.app
```

## Unsigned release IPA

The unsigned release IPA is built with `scripts/build_unsigned_ipa.sh`. It
uses the default bundle ID (`com.freeside.app`) and embeds no signing material:

```sh
./scripts/build_unsigned_ipa.sh
```

The result is `build/Freeside.ipa`. Sign it with
your own Apple Development identity before installing. For on-device IPA
re-signing, use the signed build above so your signing assets are embedded.

## Notes

- The app embeds `signing.mobileprovision`, `signing_entitlements.plist`,
  `signing_cert.pem` and `signing_key.pem` at build time so it can re-sign
  installed IPAs on-device. These files exist only in the built `.app` and in
  your local signing directory.
- The bundled profile must be the same profile that signs the app itself
  (`embedded.mobileprovision`), because the profile UUID is used for the
  expiry preference key.
- `profile.mobileprovision` must allow the device you install on.
- For widgets, extensions and notification services to share data, the
  provisioning profile must include at least one granted App Group (enable the
  **App Groups** capability for the App ID in Xcode, refresh the profile, and
  include the same group in `entitlements.plist`). Freeside injects a runtime
  shim that redirects target app/extension app-group lookups to that group.
