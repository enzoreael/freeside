#!/bin/bash
#
# Builds Freeside.app with your own signing identity and provisioning profile.
#
# Signing files are read from a directory outside the repository (default:
# ../.freeside-local, override with FREESIDE_LOCAL_DIR). It must contain:
#   config.env              BUNDLE_ID=..., TEAM_ID=..., SIGN_IDENTITY="..."
#   profile.mobileprovision Your Apple Development provisioning profile
#   entitlements.plist      Entitlements matching that profile
#   signing_cert.pem        Signing certificate (PEM)
#   signing_key.pem         Signing private key (PEM)
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOCAL_DIR="${FREESIDE_LOCAL_DIR:-$ROOT/../.freeside-local}"
DERIVED="${FREESIDE_DERIVED_DATA:-$ROOT/build/DerivedData}"

if [ ! -f "$LOCAL_DIR/config.env" ]; then
    echo "error: $LOCAL_DIR/config.env not found" >&2
    echo "Set FREESIDE_LOCAL_DIR or create the local signing directory (see scripts/README.md)." >&2
    exit 1
fi
# shellcheck disable=SC1091
source "$LOCAL_DIR/config.env"

: "${BUNDLE_ID:?BUNDLE_ID missing in config.env}"
: "${TEAM_ID:?TEAM_ID missing in config.env}"
: "${SIGN_IDENTITY:?SIGN_IDENTITY missing in config.env}"

for f in profile.mobileprovision entitlements.plist signing_cert.pem signing_key.pem; do
    if [ ! -f "$LOCAL_DIR/$f" ]; then
        echo "error: $LOCAL_DIR/$f not found" >&2
        exit 1
    fi
done

echo "==> Building Freeside ($BUNDLE_ID)"
xcodebuild \
    -project "$ROOT/Freeside.xcodeproj" \
    -scheme Freeside \
    -configuration Release \
    -derivedDataPath "$DERIVED" \
    -destination 'generic/platform=iOS' \
    build \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
    CODE_SIGN_STYLE=Automatic \
    -allowProvisioningUpdates \
    > "${TMPDIR:-/tmp}/freeside_build.log" 2>&1 || {
        echo "xcodebuild failed; last lines:" >&2
        tail -60 "${TMPDIR:-/tmp}/freeside_build.log" >&2
        exit 1
    }

APP="$DERIVED/Build/Products/Release-iphoneos/Freeside.app"
if [ ! -d "$APP" ]; then
    echo "error: built app not found at $APP" >&2
    exit 1
fi

echo "==> Embedding runtime libraries"
mkdir -p "$APP/Frameworks"
cp "$ROOT/ThirdParty/ios-arm64e/frameworks/libxpf.dylib" "$APP/Frameworks/"
cp "$ROOT/ThirdParty/ios-arm64e/frameworks/libgrabkernel2.dylib" "$APP/Frameworks/"
cp "$ROOT/ThirdParty/groupshim/libfreesidegroups.dylib" "$APP/"

echo "==> Info.plist"
PLIST="$APP/Info.plist"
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

echo "==> Embedding signing assets"
cp "$LOCAL_DIR/profile.mobileprovision" "$APP/embedded.mobileprovision"
cp "$LOCAL_DIR/profile.mobileprovision" "$APP/signing.mobileprovision"
cp "$LOCAL_DIR/entitlements.plist" "$APP/signing_entitlements.plist"
cp "$LOCAL_DIR/signing_cert.pem" "$APP/signing_cert.pem"
cp "$LOCAL_DIR/signing_key.pem" "$APP/signing_key.pem"
chmod 0644 "$APP/signing.mobileprovision" "$APP/signing_entitlements.plist" \
    "$APP/signing_cert.pem" "$APP/signing_key.pem"

echo "==> Signing"
codesign --force --sign "$SIGN_IDENTITY" \
    --entitlements "$LOCAL_DIR/entitlements.plist" \
    --generate-entitlement-der --timestamp=none \
    --identifier "$BUNDLE_ID" \
    "$APP/Frameworks/libxpf.dylib"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none \
    "$APP/Frameworks/libgrabkernel2.dylib"
codesign --force --sign "$SIGN_IDENTITY" \
    --entitlements "$LOCAL_DIR/entitlements.plist" \
    --generate-entitlement-der --timestamp=none \
    "$APP"

codesign --verify --deep --strict "$APP"
echo "==> Built $APP"
