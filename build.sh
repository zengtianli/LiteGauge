#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ "$1" != '--test-only' ]; }; then
  echo 'Usage: bash build.sh [--test-only]' >&2
  exit 2
fi
if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; then
  echo 'Building and running the tests requires an Apple Silicon Mac.' >&2
  exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo 'Install Xcode Command Line Tools (xcode-select --install) or Xcode first.' >&2
  exit 1
fi
# Use the standard selected Xcode/Command Line Tools installation. An explicit
# DEVELOPER_DIR works too; no files outside this checkout are needed.
SDK="$(xcrun --sdk macosx --show-sdk-path)"
mkdir -p build
BUILD_JOBS="${SOP_BUILD_JOBS:-$(sysctl -n hw.ncpu)}"
COMPILER=(xcrun swiftc -j "$BUILD_JOBS" -num-threads "$BUILD_JOBS" -swift-version 5 -O -whole-module-optimization -target arm64-apple-macos14.0 -sdk "$SDK")
"${COMPILER[@]}" Sources/Metrics.swift Sources/PowerInput.swift Sources/HotData.swift Sources/PairLink.swift Sources/Diagnostics.swift Sources/ResourceCare.swift Sources/BrowserRecovery.swift Sources/MemoryReclaim.swift Sources/AppClosure.swift Sources/Slim.swift Sources/SessionSummary.swift Sources/MiniResources.swift Sources/CLI.swift Tests/SessionSummaryTests.swift Tests/MiniResourcesTests.swift Tests/PairLinkTests.swift Tests/main.swift -o build/tests
build/tests
if [ "${1:-}" = '--test-only' ]; then exit 0; fi
LIFECYCLE_VENDOR="${APP_LIFECYCLE_VENDOR:-$HOME/Dev/tools/dev/lib/tools/macapp/swift-shared/vendor-lifecycle.py}"
if [ -f "$LIFECYCLE_VENDOR" ]; then python3 "$LIFECYCLE_VENDOR" --platform mac --target-source-dir "$PWD/Sources" --guide; fi
APP=build/LiteGauge.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
if [ -f icon/AppIcon.icns ]; then cp icon/AppIcon.icns "$APP/Contents/Resources/"; fi
# Hot-updatable data (HotData): bundled copies, overridden by validated files from the private channel.
cp Resources/*.json Resources/*.webp "$APP/Contents/Resources/"
# MacKit's keyboard catalog links keys.d/litegauge.json to the installed copy of this file (scripts/install.sh).
cp keys.json "$APP/Contents/Resources/keys.json"
"${COMPILER[@]}" -Xlinker -dead_strip Sources/Metrics.swift Sources/PowerInput.swift Sources/HotData.swift Sources/PairLink.swift Sources/Diagnostics.swift Sources/ResourceCare.swift Sources/BrowserRecovery.swift Sources/MemoryReclaim.swift Sources/AppClosure.swift Sources/Slim.swift Sources/SessionSummary.swift Sources/MiniResources.swift Sources/SessionSummaryUI.swift Sources/ResourceCareRuntime.swift Sources/CLI.swift Sources/ResourceActions.swift Sources/DiagnosticsUI.swift Sources/App.swift Sources/AppLifecycle.swift Sources/AppConfiguration.swift Sources/AppLifecycleUI.swift Sources/AppLifecycleCLI.swift Sources/SettingsUI.swift Sources/ProductLifecycle.swift Sources/AppShell.swift Sources/ProductBasics.swift Sources/ProductBasicsSelfTest.swift Sources/AppShortcuts.swift Sources/SettingsImport.swift Sources/LaneSignal.swift Sources/DiagnosisList.swift Sources/HomeModel.swift Sources/HomeView.swift Sources/MenuPanel.swift Sources/StatusRenderer.swift Sources/SlimCommand.swift Sources/UISelfTest.swift Sources/BatchList.swift Sources/QuickPreview.swift Sources/PageFind.swift Sources/AppGuide.swift Sources/FirstRun.swift Sources/main.swift -o "$APP/Contents/MacOS/LiteGauge"
# String Catalog (en development language, zh-Hans): swiftc has no resource phase, so compile it into en.lproj / zh-Hans.lproj.
for CATALOG in Resources/*.xcstrings; do xcrun xcstringstool compile "$CATALOG" --output-directory "$APP/Contents/Resources"; done
# 中英双名「LiteGauge · 轻仪」：Spotlight、访达搜中文、搜英文都出来（本人 2026-11-24）。
python3 "$HOME/Dev/tools/dev/lib/tools/macapp/display_name.py" stamp --project "$PWD" "$APP"
if [ -n "${CODE_SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$CODE_SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
"$APP/Contents/MacOS/LiteGauge" --version
echo "Built: $PWD/$APP"
