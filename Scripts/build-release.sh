#!/bin/sh
# Universal release build + zip: build/AgentsMonitor.zip, plus build/appcast.xml (Sparkle feed)
# when the maintainer's Sparkle EdDSA key is in the login keychain. Upload both to the release.
# Signed with the maintainer's stable "KeyLayoutSwitcher Dev" identity when it is in the keychain
# (so macOS permission grants survive updates); override with AGENTSMONITOR_SIGN_IDENTITY.
# Otherwise (CI, contributors) the build stays ad-hoc signed.
set -e
cd "$(dirname "$0")/.."
# Optional: FEEDBACK_ENDPOINT=<relay URL> turns on in-app bug reports and usage data (the repo itself has no URL).
# Unset = the build still works, but reports open GitHub in the browser and nothing is sent.
case "${FEEDBACK_ENDPOINT:-}" in ""|https://*) ;; *) echo "FEEDBACK_ENDPOINT must be an https URL" >&2; exit 1 ;; esac
xcodebuild -workspace AgentsMonitor.xcworkspace -scheme AgentsMonitor -configuration Release \
  -derivedDataPath build ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO FEEDBACK_ENDPOINT="${FEEDBACK_ENDPOINT:-}" \
  ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO build  # coverage data would put this Mac's source paths in the app
APP=build/Build/Products/Release/AgentsMonitor.app
strip -S -x "$APP/Contents/MacOS/AgentsMonitor"  # debug symbols hold source paths too; before signing
# Build the helper as a universal SwiftPM product and stage it before signing the bundle.
build_command() {
  swift build --package-path AgentsMonitorKit --scratch-path build/command -c release --arch arm64 --arch x86_64 "$@"
}
build_command --product agents-monitor
HELPER="$APP/Contents/Helpers/agents-monitor"
mkdir -p "$(dirname "$HELPER")"
cp "$(build_command --show-bin-path)/agents-monitor" "$HELPER"
strip -S -x "$HELPER"
ID="${AGENTSMONITOR_SIGN_IDENTITY:-}"
if [ -z "$ID" ] && security find-identity -v -p codesigning | grep -q "KeyLayoutSwitcher Dev"; then
  ID="KeyLayoutSwitcher Dev"
fi
if [ -n "$ID" ]; then
  ENT=$(mktemp)
  codesign -d --entitlements :- "$APP" > "$ENT" 2>/dev/null
  # Inside-out: nested bundles and Sparkle's Autoupdate tool before the app itself.
  find "$APP/Contents" -depth \( -name '*.framework' -o -name '*.xpc' -o -name '*.app' -o -name '*.dylib' \
    -o \( -name Autoupdate -type f \) \) \
    -not -path "$APP" | while read -r f; do
    codesign --force --options runtime --preserve-metadata=identifier,entitlements,flags -s "$ID" "$f"
  done
  codesign --force --options runtime -s "$ID" "$HELPER"
  codesign --force --options runtime --entitlements "$ENT" -s "$ID" "$APP"
  rm -f "$ENT"
  codesign --verify --deep --strict "$APP"
  echo "Signed with: $ID"
else
  codesign --force -s - "$HELPER"
  codesign --force --preserve-metadata=identifier,entitlements,flags -s - "$APP"
  codesign --verify --deep --strict "$APP"
  echo "Stable signing identity not found: leaving the build ad-hoc signed"
fi
rm -f build/AgentsMonitor.zip
ditto -c -k --keepParent "$APP" build/AgentsMonitor.zip
echo build/AgentsMonitor.zip

# Sparkle feed for this release only (served as the latest release's appcast.xml asset).
SPARKLE=build/SourcePackages/artifacts/sparkle/Sparkle/bin
# Only with the key whose public half the app ships; any other key makes a feed every copy refuses.
if [ "$("$SPARKLE/generate_keys" -p 2>/dev/null)" = "$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$APP/Contents/Info.plist")" ]; then
  VER=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
  D=$(mktemp -d)
  cp build/AgentsMonitor.zip "$D/"
  # Include this version and older sections so each app can show the changes it missed.
  awk -v v="## [$VER]" '($0 == v || index($0, v " - ") == 1) {f=1} f' CHANGELOG.md > "$D/AgentsMonitor.md"
  rm -f build/appcast.xml  # generate_appcast merges into an existing file
  "$SPARKLE/generate_appcast" --embed-release-notes \
    --download-url-prefix "https://github.com/roypadina/AgentsMonitor/releases/download/v$VER/" \
    -o build/appcast.xml "$D"
  rm -rf "$D"
  echo build/appcast.xml
else
  echo "Sparkle signing key (matching SUPublicEDKey) not in the keychain: no appcast.xml"
fi
