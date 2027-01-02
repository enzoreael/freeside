#!/bin/bash
#
# Builds an unsigned Freeside.ipa using the default bundle ID (com.freeside.app).
# No signing identity, provisioning profile or local signing assets are used.
# Sign the resulting IPA with your own Apple Development identity before
# installing it on a device.
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${FREESIDE_DERIVED_DATA:-$ROOT/build/DerivedData}"
OUT_DIR="$ROOT/build"
APP_NAME="Freeside.app"
IPA_PATH="$OUT_DIR/Freeside.ipa"
LOG="${TMPDIR:-/tmp}/freeside_unsigned_build.log"

echo "==> Building Freeside (unsigned)"
xcodebuild \
    -project "$ROOT/Freeside.xcodeproj" \
    -scheme Freeside \
    -configuration Release \
    -derivedDataPath "$DERIVED" \
    -destination 'generic/platform=iOS' \
    build \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGN_ENTITLEMENTS="" \
    DEVELOPMENT_TEAM="" \
    > "$LOG" 2>&1 || {
        echo "xcodebuild failed; last lines:" >&2
        tail -60 "$LOG" >&2
        exit 1
    }

APP="$DERIVED/Build/Products/Release-iphoneos/$APP_NAME"
if [ ! -d "$APP" ]; then
    echo "error: built app not found at $APP" >&2
    exit 1
fi

echo "==> Packaging unsigned IPA"
rm -rf "$OUT_DIR/Payload" "$IPA_PATH"
mkdir -p "$OUT_DIR/Payload"
cp -R "$APP" "$OUT_DIR/Payload/$APP_NAME"

# Expose the app's Documents folder in Files and register the certificate callback scheme.
PLIST="$OUT_DIR/Payload/$APP_NAME/Info.plist"
/usr/bin/plutil -replace UIFileSharingEnabled -bool YES "$PLIST" 2>/dev/null || /usr/bin/plutil -insert UIFileSharingEnabled -bool YES "$PLIST"
# Register the freeside:// URL scheme for SideStore / AltStore certificate export.
/usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$PLIST" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0 dict" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0:CFBundleURLName string com.freeside.app" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0:CFBundleURLSchemes array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0:CFBundleURLSchemes:0 string freeside" "$PLIST"

# Declare the .ipa UTI so Share Sheet and Files always map .ipa files to Freeside.
/usr/libexec/PlistBuddy -c "Delete :UTImportedTypeDeclarations" "$PLIST" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:0 dict" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:0:UTTypeIdentifier string com.apple.itunes.ipa" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:0:UTTypeDescription string iOS App Archive" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:0:UTTypeConformsTo array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:0:UTTypeConformsTo:0 string public.data" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:0:UTTypeConformsTo:1 string public.zip-archive" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:0:UTTypeTagSpecification dict" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:0:UTTypeTagSpecification:public.filename-extension array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:0:UTTypeTagSpecification:public.filename-extension:0 string ipa" "$PLIST"

# Claim .ipa files so Freeside appears in the share sheet and Files "Open In".
/usr/libexec/PlistBuddy -c "Delete :CFBundleDocumentTypes" "$PLIST" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:0 dict" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:0:CFBundleTypeName string iOS App Archive" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:0:CFBundleTypeRole string Viewer" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:0:LSHandlerRank string Alternate" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:0:LSItemContentTypes array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:0:LSItemContentTypes:0 string com.apple.itunes.ipa" "$PLIST"

# Pairing listener: Freeside shows up under Settings > Privacy & Security > Developer Mode.
/usr/libexec/PlistBuddy -c "Delete :NSBonjourServices" "$PLIST" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :NSBonjourServices array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :NSBonjourServices:0 string _remotepairing-pairable-host._tcp" "$PLIST"
/usr/libexec/PlistBuddy -c "Delete :NSLocalNetworkUsageDescription" "$PLIST" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :NSLocalNetworkUsageDescription string Freeside shows up in the Settings of this iPhone so you can pair it. Nothing leaves your iPhone." "$PLIST"
/usr/libexec/PlistBuddy -c "Delete :UIBackgroundModes" "$PLIST" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :UIBackgroundModes array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UIBackgroundModes:0 string audio" "$PLIST"

# Embed the runtime libraries the engine loads at runtime.
mkdir -p "$OUT_DIR/Payload/$APP_NAME/Frameworks"
cp "$ROOT/ThirdParty/ios-arm64e/frameworks/libxpf.dylib" "$OUT_DIR/Payload/$APP_NAME/Frameworks/"
cp "$ROOT/ThirdParty/ios-arm64e/frameworks/libgrabkernel2.dylib" "$OUT_DIR/Payload/$APP_NAME/Frameworks/"
# Runtime shim that redirects target app/extension app-group lookups to the
# app group granted by the imported provisioning profile.
cp "$ROOT/ThirdParty/groupshim/libfreesidegroups.dylib" "$OUT_DIR/Payload/$APP_NAME/"

# Never include signing material in the unsigned release IPA.
rm -rf "$OUT_DIR/Payload/$APP_NAME/_CodeSignature"
rm -f "$OUT_DIR/Payload/$APP_NAME/embedded.mobileprovision" \
      "$OUT_DIR/Payload/$APP_NAME/signing.mobileprovision" \
      "$OUT_DIR/Payload/$APP_NAME/signing_entitlements.plist" \
      "$OUT_DIR/Payload/$APP_NAME/signing_cert.pem" \
      "$OUT_DIR/Payload/$APP_NAME/signing_key.pem"

(cd "$OUT_DIR" && /usr/bin/zip -qry "$IPA_PATH" Payload)
rm -rf "$OUT_DIR/Payload"
echo "==> Built $IPA_PATH"
