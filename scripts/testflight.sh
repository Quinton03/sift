#!/usr/bin/env bash
# Sift: archive, check, export and upload a TestFlight build (docs/RELEASE.md).
# Same path as Stellar Bard's scripts/testflight.sh.
#
# Run on the M1 Air in a clone of this repo:
#   ASC_KEY_ID=<id> ASC_ISSUER_ID=<issuer> ASC_P8_PATH=<path to AuthKey_<id>.p8> scripts/testflight.sh [options]
# Options:
#   --no-upload   stop after the export (signed .ipa on disk)
#   --unsigned    archive with no signing (checks only; proves the Release build compiles)
#   --no-bump     keep the build number in project.yml
# Env:
#   SIFT_SIGNING_KEYCHAIN           keychain with the team's signing keys. Default: the Air's
#                                   ~/Library/Keychains/vocab-signing.keychain-db (the same team and
#                                   development certificate). Over SSH the login keychain is locked,
#                                   so Xcode cannot use it. Never sign with the login keychain.
#   SIFT_SIGNING_KEYCHAIN_PASSWORD_FILE  its password file (default ~/.vocab-signing/keychain-password).
# Never put a password or key on a command line: `ps` shows argv to every process on the Mac.
set -euo pipefail

UPLOAD=1 SIGNED=1 BUMP=1
for arg in "$@"; do
  case "$arg" in
    --no-upload) UPLOAD=0 ;;
    --unsigned) SIGNED=0 UPLOAD=0 ;;
    --no-bump) BUMP=0 ;;
    *) echo "unknown option $arg" >&2; exit 2 ;;
  esac
done

# Homebrew after /usr/bin: Homebrew rsync breaks the .ipa export ("Copy failed").
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH:/opt/homebrew/bin"
command -v xcodebuild >/dev/null || { echo "xcodebuild not found: run this on the Mac" >&2; exit 1; }
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
OUT_DIR="$ROOT/build/testflight"
ARCHIVE="$OUT_DIR/Sift.xcarchive"
EXPORT_DIR="$OUT_DIR/export"
mkdir -p "$OUT_DIR"

# 1. Build number.
current=$(perl -ne 'print $1 if /^\s*CURRENT_PROJECT_VERSION:\s*"?(\d+)"?/' project.yml)
[ -n "$current" ] || { echo "CURRENT_PROJECT_VERSION not found in project.yml" >&2; exit 1; }
if [ "$BUMP" = 1 ]; then
  build=$((current + 1))
  perl -pi -e "s/^(\s*CURRENT_PROJECT_VERSION:\s*)\"?\d+\"?/\${1}\"$build\"/" project.yml
else
  build=$current
fi
version=$(perl -ne 'print $1 if /^\s*MARKETING_VERSION:\s*"?([0-9.]+)"?/' project.yml)
echo "== Sift $version ($build)"

# 2. Project (Sift.xcodeproj is generated from project.yml).
xcodegen generate --quiet

# 3. Archive. Release has no DEBUG condition, so the launch-arg code is left out.
auth=()
if [ "$SIGNED" = 1 ]; then
  : "${ASC_KEY_ID:?set ASC_KEY_ID}" "${ASC_ISSUER_ID:?set ASC_ISSUER_ID}" "${ASC_P8_PATH:?set ASC_P8_PATH}"
  [ -f "$ASC_P8_PATH" ] || { echo "no .p8 at ASC_P8_PATH" >&2; exit 1; }
  auth=(-allowProvisioningUpdates
        -authenticationKeyPath "$ASC_P8_PATH"
        -authenticationKeyID "$ASC_KEY_ID"
        -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  signing=()
else
  signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=)
fi

# Signing keychain. The user's keychain list and default are put back on exit, whatever happens.
KC=${SIFT_SIGNING_KEYCHAIN:-$HOME/Library/Keychains/vocab-signing.keychain-db}
KC_PW_FILE=${SIFT_SIGNING_KEYCHAIN_PASSWORD_FILE:-$HOME/.vocab-signing/keychain-password}
kc_ready=0
if [ "$SIGNED" = 1 ] && [ -f "$KC" ] && [ -f "$KC_PW_FILE" ]; then
  kc_pw=$(cat "$KC_PW_FILE")
  old_default=$(security default-keychain -d user | tr -d ' "')
  old_list=$(security list-keychains -d user | tr -d ' "' | grep -v "^$KC\$" || true)
  restore_keychains() {
    security list-keychains -d user -s $old_list
    security default-keychain -d user -s "$old_default"
  }
  trap restore_keychains EXIT
  # The password goes to `security -i` on stdin, never on a command line.
  printf 'unlock-keychain -p "%s" "%s"\n' "$kc_pw" "$KC" | security -i >/dev/null
  # A locked signing keychain makes codesign ask for its password in a GUI dialog nobody answers.
  if [ -f "$HOME/.q-planner/worker-mac" ]; then
    security set-keychain-settings "$KC"
  else
    security set-keychain-settings -lut 7200 "$KC"
  fi
  security list-keychains -d user -s "$KC" $old_list
  security default-keychain -d user -s "$KC"
  kc_ready=1
  echo "== Signing keychain: $KC (default until this script ends)"
fi
allow_codesign() {
  [ "$kc_ready" = 1 ] || return 0
  printf 'set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "%s" "%s"\n' "$kc_pw" "$KC" \
    | security -i >/dev/null 2>&1 || true
}

archive() {
  rm -rf "$ARCHIVE"
  xcodebuild archive \
    -project Sift.xcodeproj -scheme Sift -configuration Release \
    -destination generic/platform=iOS \
    -archivePath "$ARCHIVE" \
    -derivedDataPath "$OUT_DIR/DerivedData" \
    ${auth[@]+"${auth[@]}"} ${signing[@]+"${signing[@]}"} \
    > "$OUT_DIR/archive.log" 2>&1 || true
  grep -E '^(\*\*|error:|.*: error:)' "$OUT_DIR/archive.log" || true
}
allow_codesign
archive
if [ ! -d "$ARCHIVE/Products/Applications/Sift.app" ] && [ "$kc_ready" = 1 ] \
   && grep -q 'errSecInternalComponent' "$OUT_DIR/archive.log"; then
  echo "== New signing key: letting codesign use it, archiving again"
  allow_codesign
  archive
fi
[ -d "$ARCHIVE/Products/Applications/Sift.app" ] || {
  echo "archive failed; last lines of $OUT_DIR/archive.log:" >&2
  grep -E 'error' "$OUT_DIR/archive.log" | tail -20 >&2
  exit 1
}

# 4. Checks on what was archived (before anything is exported or uploaded).
APP="$ARCHIVE/Products/Applications/Sift.app"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Info.plist" 2>/dev/null || true; }
fail=0
check() { if [ "$1" = ok ]; then echo "  ok    $2"; else echo "  FAIL  $2"; fail=1; fi; }
echo "== Checks"
[ "$(plist CFBundleIdentifier)" = com.quinton.sift ] && r=ok || r=no; check $r "bundle id $(plist CFBundleIdentifier)"
[ "$(plist CFBundleShortVersionString)" = "$version" ] && r=ok || r=no; check $r "version $(plist CFBundleShortVersionString)"
[ "$(plist CFBundleVersion)" = "$build" ] && r=ok || r=no; check $r "build number $(plist CFBundleVersion)"
[ "$(plist ITSAppUsesNonExemptEncryption)" = false ] && r=ok || r=no; check $r "ITSAppUsesNonExemptEncryption false"
[ -f "$APP/PrivacyInfo.xcprivacy" ] && plutil -lint -s "$APP/PrivacyInfo.xcprivacy" && r=ok || r=no; check $r "privacy manifest"
[ "$(plist UIDeviceFamily:0)" = 1 ] && [ "$(plist UIDeviceFamily:1)" = 2 ] && [ -z "$(plist UIDeviceFamily:2)" ] && r=ok || r=no
check $r "iPhone and iPad"
modes=$(plist UIBackgroundModes)
grep -qE '^[[:space:]]*audio$' <<<"$modes" && grep -qE '^[[:space:]]*remote-notification$' <<<"$modes" && r=ok || r=no
check $r "background modes: audio + remote-notification (sync)"
[ -n "$(plist NSMicrophoneUsageDescription)" ] && [ -n "$(plist NSSpeechRecognitionUsageDescription)" ] && r=ok || r=no
check $r "microphone + speech usage text"
[ -f "$APP/InterVariable.ttf" ] && r=ok || r=no; check $r "Inter font bundled"
[ -f "$APP/Assets.car" ] && r=ok || r=no; check $r "asset catalog (icon, colors)"
if strings "$APP/Sift" | grep -qE -- '-uiSeed|-uiScreen|-uiDemoRecorder|-uiAppearance|-uiChatGPT|-uiAuthLoopback|-uiNoCloud|-uiCKSchemaDryRun|-uiForceCompact|-uiFlipSizeAt|/debug/start'; then r=no; else r=ok; fi
check $r "no DEBUG launch-arg strings in the binary"
# No API keys of ours ship in the app: users paste their own key in Settings (Keychain).
if strings -a "$APP/Sift" | grep -qE 'sk-[A-Za-z0-9_-]{20,}'; then r=no; else r=ok; fi
check $r "no API key in the binary"
[ "$fail" = 0 ] || { echo "checks failed" >&2; exit 1; }
if [ "$SIGNED" = 0 ]; then
  echo "== Unsigned archive at $ARCHIVE (no export: an .ipa for TestFlight must be signed)"
  exit 0
fi

# 5. Export an App Store Connect .ipa to disk (destination export = no upload).
cat > "$OUT_DIR/ExportOptions.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>export</string>
	<key>teamID</key>
	<string>U7YDV678FK</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>uploadSymbols</key>
	<true/>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
</dict>
</plist>
PLIST
rm -rf "$EXPORT_DIR"
allow_codesign
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$OUT_DIR/ExportOptions.plist" \
  -exportPath "$EXPORT_DIR" \
  ${auth[@]+"${auth[@]}"} \
  > "$OUT_DIR/export.log" 2>&1 || true
grep -E '^(\*\*|error:)' "$OUT_DIR/export.log" || true
[ -f "$EXPORT_DIR/Sift.ipa" ] || { echo "export failed: see $OUT_DIR/export.log" >&2; exit 1; }

# 6. Checks on the signed .ipa: the App Store profile must carry iCloud (CloudKit) and push for production.
echo "== Signed entitlements"
IPA_DIR="$OUT_DIR/ipa"
rm -rf "$IPA_DIR" && mkdir -p "$IPA_DIR"
unzip -q "$EXPORT_DIR/Sift.ipa" -d "$IPA_DIR"
ENT="$OUT_DIR/entitlements.plist"
codesign -d --entitlements :- "$IPA_DIR/Payload/Sift.app" > "$ENT" 2>/dev/null || true
ent() { /usr/libexec/PlistBuddy -c "Print :$1" "$ENT" 2>/dev/null || true; }
grep -q 'iCloud.com.quinton.sift' <<<"$(ent com.apple.developer.icloud-container-identifiers)" && r=ok || r=no
check $r "iCloud container iCloud.com.quinton.sift"
grep -q 'CloudKit' <<<"$(ent com.apple.developer.icloud-services)" && r=ok || r=no; check $r "iCloud services: CloudKit"
[ "$(ent aps-environment)" = production ] && r=ok || r=no; check $r "aps-environment production"
[ "$fail" = 0 ] || { echo "signed entitlement checks failed (see $ENT)" >&2; exit 1; }
echo "== Exported $EXPORT_DIR/Sift.ipa ($version build $build)"
if [ "$BUMP" = 1 ]; then
  echo "   Commit the bumped build number: git add project.yml && git commit -m \"Build $build\""
fi

[ "$UPLOAD" = 1 ] || exit 0

# 7. Upload. Apple processes it (about 5-30 minutes) before it shows in TestFlight. Then it
#    joins the internal group "Sift Internal" by itself (docs/RELEASE.md).
echo "== Uploading to App Store Connect"
xcrun altool --upload-app --type ios --file "$EXPORT_DIR/Sift.ipa" \
  --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" --p8-file-path "$ASC_P8_PATH" \
  > "$OUT_DIR/upload.log" 2>&1 || { echo "upload failed; $OUT_DIR/upload.log:" >&2; tail -30 "$OUT_DIR/upload.log" >&2; exit 1; }
# altool can exit 0 after an error (e.g. "Cannot determine the Apple ID from Bundle ID": no app record yet).
if grep -q 'ERROR:' "$OUT_DIR/upload.log" || ! grep -qiE 'UPLOAD SUCCEEDED|Delivery UUID|No errors' "$OUT_DIR/upload.log"; then
  echo "upload failed; $OUT_DIR/upload.log:" >&2; tail -30 "$OUT_DIR/upload.log" >&2; exit 1
fi
grep -iE 'UPLOAD SUCCEEDED|Delivery UUID|No errors' "$OUT_DIR/upload.log"
echo "== Uploaded $version ($build)"
