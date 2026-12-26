#!/bin/bash
# Builds a Developer ID signed, notarised Release of LogiMouse and installs it as /Applications/LogiMouse.app.
# It archives with Xcode's automatic signing, exports the archive for Developer ID, notarises and staples. Xcode finds
# or makes the certificates. It changes nothing in git: publish.sh makes a new version, and uses this to build it.
#
# One-time setup:
#   1. Sign in to Xcode with your Apple Developer account (Settings > Accounts). Developer ID needs a paid membership.
#      Then under Manage Certificates, add a Developer ID Application certificate if there isn't one on this Mac.
#   2. Copy Local.xcconfig.example to Local.xcconfig and set DEVELOPMENT_TEAM to your team ID.
#   3. Store notarisation credentials in the keychain:
#        xcrun notarytool store-credentials brad-notary --apple-id <your Apple ID> --team-id <team id>
#      (it asks for an app-specific password from account.apple.com; another profile name: NOTARY_PROFILE=<name>)
#
# Usage:  ./scripts/build.sh [--open] [--no-notarize] [--no-install]
#   --open          launch the installed app afterwards (it is reopened anyway if it was running)
#   --no-notarize   do not send the app to Apple's notary service (quicker; fine for this Mac only)
#   --no-install    leave /Applications alone
# Output: build/release/LogiMouse.app, and LogiMouse.dmg beside it for other Macs (only when notarised).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
BUNDLE_ID=au.bradleyford.LogiMouse
DEST=/Applications/LogiMouse.app
STAGED=/Applications/.LogiMouse.installing.app
PROFILE_NAME="${NOTARY_PROFILE:-brad-notary}"
OPEN=0
NOTARIZE=1
INSTALL=1
for a in "$@"; do
  case "$a" in
    --open) OPEN=1 ;;
    --no-notarize) NOTARIZE=0 ;;
    --no-install) INSTALL=0 ;;
    -h|--help) sed -n '2,/^set /p' scripts/build.sh | sed '$d'; exit 0 ;;
    *) echo "unknown option: $a" >&2; exit 2 ;;
  esac
done

die() { echo "error: $*" >&2; exit 1; }
[ "$(uname)" = Darwin ] || die "LogiMouse can only be built on a Mac"
command -v xcodebuild >/dev/null || die "xcodebuild not found (install Xcode and run xcode-select)"

# --- Team (Local.xcconfig, read by Config.xcconfig) ------------------------------------------------
[ -f Local.xcconfig ] || die "no Local.xcconfig: copy Local.xcconfig.example and set DEVELOPMENT_TEAM"
TEAM_ID=$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*\([A-Z0-9]\{10\}\).*/\1/p' Local.xcconfig | tail -n 1)
[ -n "$TEAM_ID" ] || die "no 10-character DEVELOPMENT_TEAM in Local.xcconfig"

OUT="$ROOT/build/release"
ARCHIVE="$OUT/LogiMouse.xcarchive"
APP="$OUT/LogiMouse.app"
DMG="$OUT/LogiMouse.dmg"
rm -rf "$OUT"   # nothing is left over from an earlier build
mkdir -p "$OUT"

# --- Archive and export --------------------------------------------------------------------------
# Config.xcconfig signs manually, and Xcode exports a manually signed archive only with manual signing. Automatic
# signing here lets the export find or make the Developer ID certificate.
echo "==> Archiving"
xcodebuild archive \
  -project LogiMouse.xcodeproj \
  -scheme LogiMouse \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE" \
  -derivedDataPath build \
  -allowProvisioningUpdates \
  -quiet \
  CODE_SIGN_STYLE=Automatic \
  CODE_SIGN_IDENTITY="Apple Development"

echo "==> Exporting with Developer ID"
cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>developer-id</string>
  <key>signingStyle</key>
  <string>automatic</string>
  <key>teamID</key>
  <string>$TEAM_ID</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$OUT" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -allowProvisioningUpdates

[ -d "$APP" ] || die "the export finished but $APP is missing"

# --- Check the product ---------------------------------------------------------------------------
echo "==> Checking the signature"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null || true; }
[ "$(plist CFBundleIdentifier)" = "$BUNDLE_ID" ] || die "bundle id is '$(plist CFBundleIdentifier)', expected $BUNDLE_ID"
[ "$(plist CFBundleIconName)" = "AppIcon" ] || die "CFBundleIconName is not AppIcon"
[ -f "$APP/Contents/Resources/Assets.car" ] || die "no compiled asset catalog (icon) in the app"
codesign --verify --deep --strict --verbose=2 "$APP" || die "signature does not verify"
BUILT_FOR=$(lipo -archs "$APP/Contents/MacOS/LogiMouse" 2>/dev/null || true)
[ "$BUILT_FOR" = "arm64" ] || die "the app is built for '$BUILT_FOR', expected arm64 only"
SIGNATURE=$(codesign -dvv "$APP" 2>&1)
SIGNED_TEAM=$(sed -n 's/^TeamIdentifier=//p' <<<"$SIGNATURE")
[ "$SIGNED_TEAM" = "$TEAM_ID" ] || die "signed with team '$SIGNED_TEAM', expected $TEAM_ID"
SIGNED_BY=$(sed -n 's/^Authority=//p' <<<"$SIGNATURE" | head -n 1)
case "$SIGNED_BY" in
  "Developer ID Application: "*) ;;
  *) die "signed by '$SIGNED_BY', expected a Developer ID Application certificate" ;;
esac
# Either of these would let other programs use LogiMouse's Accessibility permission.
case "$SIGNATURE" in
  *"(runtime)"*) ;;
  *) die "the build doesn't have Hardened Runtime" ;;
esac
ENTITLEMENTS=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null) || die "the signed entitlements cannot be read"
case "$ENTITLEMENTS" in
  *com.apple.security.get-task-allow*) die "the build has get-task-allow, which lets other programs attach to LogiMouse" ;;
esac
echo "    signed by $SIGNED_BY"

# --- Notarise ------------------------------------------------------------------------------------
# Sends a file to Apple and waits for the answer.
notarise() {
  local log="$OUT/notary-$(basename "$1").log" id
  xcrun notarytool submit "$1" --keychain-profile "$PROFILE_NAME" --wait 2>&1 | tee "$log" || true
  if grep -q '^ *status: Accepted' "$log"; then return; fi
  id=$(sed -n 's/^ *id: //p' "$log" | head -n 1)
  [ -z "$id" ] || die "Apple has not accepted $(basename "$1"). The reasons: xcrun notarytool log $id --keychain-profile $PROFILE_NAME"
  die "$(basename "$1") could not be sent (see above). If the credentials are missing, store them once:
  xcrun notarytool store-credentials $PROFILE_NAME --apple-id <your Apple ID> --team-id $TEAM_ID
./scripts/build.sh --no-notarize installs without notarising (this Mac only)"
}

if [ "$NOTARIZE" = 1 ]; then
  # Xcode can sign the app with a certificate that Apple keeps, but the disk image needs one on this Mac.
  IDENTITY=$(security find-identity -v -p codesigning | awk -v name="\"$SIGNED_BY\"" 'index($0, name) { print $2; exit }')
  [ -n "$IDENTITY" ] || die "the certificate '$SIGNED_BY' isn't in this Mac's keychain, so the disk image can't be signed.
Add one in Xcode: Settings > Accounts > Manage Certificates > + > Developer ID Application"

  # The app is notarised and stapled before it goes into the disk image, so that a copy dragged out of it also opens
  # without a network connection.
  echo "==> Notarising the app (this can take a few minutes)"
  UPLOAD="$OUT/LogiMouse.zip"   # notarytool doesn't take a bare app
  ditto -c -k --keepParent "$APP" "$UPLOAD"
  notarise "$UPLOAD"
  rm -f "$UPLOAD"
  xcrun stapler staple "$APP"
  spctl --assess --type execute --verbose "$APP"

  echo "==> Making the disk image"
  CONTENTS="$OUT/dmg"
  mkdir "$CONTENTS"
  ditto "$APP" "$CONTENTS/LogiMouse.app"
  ln -s /Applications "$CONTENTS/Applications"
  hdiutil create -quiet -volname LogiMouse -srcfolder "$CONTENTS" -format UDZO "$DMG"
  rm -rf "$CONTENTS"
  codesign --sign "$IDENTITY" --timestamp "$DMG"

  echo "==> Notarising the disk image"
  notarise "$DMG"
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG"
  echo "    for other Macs: $DMG"
fi
echo "==> Built: $APP"
[ "$INSTALL" = 1 ] || exit 0

# --- Install -------------------------------------------------------------------------------------
# Ask it to quit rather than killing it, so it hands the mouse back to macOS.
running() { pgrep -xq LogiMouse; }
if running; then
  echo "==> Quitting LogiMouse"
  OPEN=1
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do running || break; sleep 0.5; done
  if running; then die "LogiMouse is still running. Quit it from its menu bar icon, then run this again."; fi
fi

# Copy first, then swap, so a failed copy leaves the installed app alone.
echo "==> Installing to $DEST"
trap 'rm -rf "$STAGED"' EXIT
rm -rf "$STAGED"
ditto "$APP" "$STAGED"
rm -rf "$DEST"
mv "$STAGED" "$DEST"
# Refresh Launch Services so Finder picks up the icon.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" || true

echo "==> Installed $DEST ($(plist CFBundleShortVersionString), build $(plist CFBundleVersion))"
if [ "$OPEN" = 1 ]; then open "$DEST"; fi
