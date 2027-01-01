# Prompt to send to the coding agent

Read `docs/APPLE_ID_PROFILES_HANDOFF.md` in this repository and implement the full feature described there.

Goal: let Freeside create Apple-signed provisioning profiles inside the app using the user's own Apple ID and 2FA, so it’s easier for people who don’t know how to create provisioning profiles and don’t want to use Zeus, SideStore, AltStore or Xcode just to get an app working.

The current app already:
- keeps multiple imported profiles in `Documents/SigningProfiles`,
- automatically matches an app to its profile (exact App ID, `bundle.TEAMID`, wildcard),
- passes the matched profile per install to the engine,
- has Use profile App ID off by default in Install options.

What is missing:
- in-app Apple ID sign-in + 2FA,
- Apple developer portal calls to find/create the App ID, register the device, create/download the profile for the app's Bundle ID and existing certificate,
- a **Create profile for <App>** action when Install options has Use profile App ID on and no matching profile exists,
- saving the new profile into `Documents/SigningProfiles` and refreshing `SigningProfileCatalog` so it is selected automatically.

Important limit: on a free Personal Team Apple allows only 10 new App IDs per rolling 7 days. One tap creates at most one App ID (only if the app has none yet) and one profile. Reuse existing App IDs/profiles so that costs 0 new weekly slots. Deleting an App ID does not reset the limit. Handle Apple's limit error plainly and do not fake profiles.

Requirements:
- Keep credentials, 2FA codes, tokens and signing assets out of logs, docs and the repo; use Keychain for tokens and never log them.
- Follow `DESIGN.md` and the existing SwiftUI/Popup/RunView style.
- Do not modify Apple-signed profiles locally or fake profiles.
- Rebuild `build/Freeside.ipa` unsigned, verify no signing assets are inside, and update docs/screenshots and the SHA-256.
- Test on a real iPhone with a real Apple ID/2FA and confirm Geometry (or another app without a profile) gets its own matching profile and both Bundle ID and Signed as match when Use profile App ID is on.

Start by reading `docs/APPLE_ID_PROFILES_HANDOFF.md` fully.
