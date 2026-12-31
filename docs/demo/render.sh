#!/bin/bash
# Regenerates the Agents Monitor demo from scratch: build the real AgentsMonitorKit, compile the app's real view files + kit + scene, render
# frames offscreen (no window is ever shown, nothing is clicked or captured, no credential or Keychain is read, the installed app is never
# launched), encode. One command: ./render.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
KIT="${KIT:-$HERE}"; [ -f "$KIT/DemoKit.swift" ] || KIT="$HERE/../kit"          # repo: kit is vendored next to this file
APP="${APP_SRC:-$HERE/../..}"                                                   # repo: docs/demo -> repo root
GIF="${GIF:-$HERE/../demo.gif}"                                                 # repo: docs/demo.gif
BUILD="${BUILD:-${TMPDIR:-/tmp}/agents-monitor-demo}"                           # never inside the repo (hundreds of MB of frames)
mkdir -p "$BUILD"
cp "$APP/CHANGELOG.md" "$BUILD/"
# The app's logic lives in the AgentsMonitorKit package; the view files `import AgentsMonitorKit`, so build it as a static module.
KIT_SRC="$APP/AgentsMonitorKit/Sources/AgentsMonitorKit"
swiftc -swift-version 5 -O -emit-library -static -module-name AgentsMonitorKit -emit-module -emit-module-path "$BUILD/AgentsMonitorKit.swiftmodule" -suppress-warnings \
  -o "$BUILD/libAgentsMonitorKit.a" "$KIT_SRC"/*.swift "$KIT_SRC"/CommandChannel/*.swift "$KIT_SRC"/Commands/*.swift
# The look: PadinaDesignSystem at the version the app pins, as a static module.
PDS="$BUILD/PadinaDesignSystem"; PDS_VERSION=0.1.6 PDS_COMMIT=b912eb17f2e8630159590f351555afb927e1b94e
[ -d "$PDS" ] || git clone -q --depth 1 --branch "$PDS_VERSION" https://github.com/roypadina/PadinaDesignSystem "$PDS"
[ "$(git -C "$PDS" rev-parse HEAD)" = "$PDS_COMMIT" ] || { echo "PadinaDesignSystem is not the pinned commit" >&2; exit 1; }
"$PDS/Scripts/build-module.sh" "$BUILD/pds" "$(uname -m)-apple-macos14"
# The same view files Scripts/render-screenshots compiles (+ its offscreen stand-in for the AppKit progress bar).
V="$APP/AgentsMonitor"
swiftc -D DEMO -swift-version 5 -parse-as-library -O -suppress-warnings -I "$BUILD" -L "$BUILD" -lAgentsMonitorKit -I "$BUILD/pds" -L "$BUILD/pds" -lPadinaDesignSystem -o "$BUILD/demo" \
  "$KIT/DemoKit.swift" "$HERE/scene.swift" \
  "$V/AccountRows.swift" "$V/AccountCards.swift" "$V/AccountFileSheets.swift" "$V/AppearanceSettings.swift" "$V/HistoryViews.swift" "$V/MenuBarLabel.swift" "$V/Notifier.swift" "$V/OpenRouterSettings.swift" "$V/OpenRouterViews.swift" "$V/PopoverView.swift" "$V/ProviderBadge.swift" \
  "$V/SettingsView.swift" "$V/SettingsWindow.swift" "$V/ToastPanel.swift" "$V/WelcomeWindow.swift" "$V/Theme.swift" "$V/AppLook.swift" "$V/PopupStyles.swift" "$V/PopupSourceTag.swift" "$V/AlertStyles.swift" "$V/AnthropicSpendViews.swift" "$V/KeyDetails.swift" "$V/KeySection.swift" "$V/APIKeysSettings.swift" "$V/SupportPrompt.swift" "$V/GuideContent.swift" "$V/GuideState.swift" "$V/Changelog.swift" "$V/PopupMove.swift" "$V/GuideWindow.swift" "$V/UsageData.swift" "$V/UsageSettings.swift" "$V/FeedbackCard.swift" "$V/FeedbackKit.swift" \
  "$APP/Scripts/render-screenshots/Sources/render/ProgressStandIn.swift" "$APP/Scripts/render-screenshots/Sources/render/UpdatesStandIn.swift" "$APP/Scripts/render-screenshots/Sources/render/StatusMenuStandIn.swift"
rm -rf "$BUILD/frames"
"$BUILD/demo" "$BUILD/frames" 30 -AppleLocale en_US -AppleLanguages "(en)"      # en_US: "9:41 AM"-style times
POSTER=${POSTER:-168}  # popover with the Work card open (shows the app, never the empty desktop)
"$KIT/encode.sh" "$BUILD/frames" "$GIF" "${MP4:-}" "${WEBP:-}" "${POSTER:-}"
rm -rf "$BUILD/frames"                                                            # only after a successful encode (set -e)
