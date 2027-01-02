#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ "$1" != '--diagnosis-only' ] && [ "$1" != '--panel-only' ] && [ "$1" != '--english' ]; }; then
  echo 'Usage: bash scripts/capture-media.sh [--diagnosis-only|--panel-only|--english]' >&2
  exit 2
fi
mkdir -p build/media docs/media
JOBS="${SOP_BUILD_JOBS:-$(sysctl -n hw.ncpu)}"
xcrun swiftc -j "$JOBS" -num-threads "$JOBS" -whole-module-optimization -swift-version 5 -O -sdk "$(xcrun --sdk macosx --show-sdk-path)" Sources/Metrics.swift Sources/PowerInput.swift Sources/HotData.swift Sources/PairLink.swift Sources/Diagnostics.swift Sources/ResourceCare.swift Sources/BrowserRecovery.swift Sources/MemoryReclaim.swift Sources/AppClosure.swift Sources/Slim.swift Sources/SessionSummary.swift Sources/MiniResources.swift Sources/SessionSummaryUI.swift Sources/ResourceCareRuntime.swift Sources/CLI.swift Sources/ResourceActions.swift Sources/DiagnosticsUI.swift Sources/App.swift Sources/AppLifecycle.swift Sources/AppConfiguration.swift Sources/AppLifecycleUI.swift Sources/AppLifecycleCLI.swift Sources/SettingsUI.swift Sources/ProductLifecycle.swift Sources/AppShell.swift Sources/ProductBasics.swift Sources/ProductBasicsSelfTest.swift Sources/AppShortcuts.swift Sources/SettingsImport.swift Sources/LaneSignal.swift Sources/DiagnosisList.swift Sources/HomeModel.swift Sources/HomeView.swift Sources/MenuPanel.swift Sources/StatusRenderer.swift Sources/SlimCommand.swift Sources/UISelfTest.swift Sources/BatchList.swift Sources/QuickPreview.swift Sources/PageFind.swift Sources/AppGuide.swift Sources/FirstRun.swift scripts/capture/main.swift -o build/media/capture
# The panel looks for its pictures next to the executable.
cp Resources/*.webp build/media/
if [ "${1:-}" = '--english' ]; then
  # Same renderer and example values with the app's English strings; the Chinese media stay untouched.
  # A bare executable has no String Catalog, so it runs from a small bundle carrying the compiled one.
  BUNDLE=build/media-en/Capture.app/Contents
  rm -rf build/media-en
  mkdir -p "$BUNDLE/MacOS" "$BUNDLE/Resources"
  cp build/media/capture "$BUNDLE/MacOS/capture"; cp Resources/*.webp "$BUNDLE/Resources/"
  for CATALOG in Resources/*.xcstrings; do xcrun xcstringstool compile "$CATALOG" --output-directory "$BUNDLE/Resources"; done
  plutil -create xml1 "$BUNDLE/Info.plist"
  plutil -insert CFBundleIdentifier -string cyou.tianli.litegauge.media-capture "$BUNDLE/Info.plist"
  plutil -insert CFBundleExecutable -string capture "$BUNDLE/Info.plist"
  plutil -insert CFBundleDevelopmentRegion -string en "$BUNDLE/Info.plist"
  plutil -insert LSUIElement -bool true "$BUNDLE/Info.plist"
  "$BUNDLE/MacOS/capture" build/media-en/shots --diagnosis-only --english -AppleLanguages '(en)' -AppleLocale en_US
  cp build/media-en/shots/panel.png docs/media/panel-en.png
  cp build/media-en/shots/diagnosis.png docs/media/diagnosis-en.png
  python3 - <<'PY'
import datetime, hashlib, json, pathlib, plistlib
root = pathlib.Path('.')
path = root/'docs/media/manifest.json'
manifest = json.loads(path.read_text())
sha = lambda p: hashlib.sha256((root/p).read_bytes()).hexdigest()
manifest['english_screenshots'] = {
    'version': plistlib.loads((root/'Info.plist').read_bytes())['CFBundleShortVersionString'],
    'recorded_at': datetime.datetime.now().astimezone().isoformat(),
    'method': 'The same production AppKit views and example values as the Chinese screenshots, rendered offscreen with the English String Catalog. The video is not re-recorded in English: it shows the Chinese interface with demo.en.vtt captions.',
    'images_sha256': {name: sha('docs/media/' + name) for name in ('panel-en.png', 'diagnosis-en.png')},
    'sources_sha256': {name: sha(name) for name in ('Sources/MenuPanel.swift', 'Sources/DiagnosticsUI.swift', 'Sources/DiagnosisList.swift', 'Resources/Localizable.xcstrings', 'scripts/capture/main.swift')},
}
path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2)+'\n')
PY
  echo 'English screenshots: docs/media/panel-en.png, docs/media/diagnosis-en.png; Chinese media unchanged.'
  exit 0
fi
if [ "${1:-}" = '--panel-only' ]; then
  build/media/capture build/media --panel-only
  cp build/media/panel.png docs/media/panel.png
  cp build/media/menubar.png docs/media/menubar.png
  python3 - <<'PY'
import datetime, hashlib, json, pathlib, plistlib
root = pathlib.Path('.')
path = root/'docs/media/manifest.json'
manifest = json.loads(path.read_text())
manifest['metadata_scope'] = 'Top-level version/time and video coverage describe the retained video; panel and menubar below record the current screenshots independently.'
manifest['panel'] = {
    'version': plistlib.loads((root/'Info.plist').read_bytes())['CFBundleShortVersionString'],
    'recorded_at': datetime.datetime.now().astimezone().isoformat(),
    'method': 'Complete production MenuPanel rendered offscreen in a never-ordered AppKit window.',
    'coverage': 'Production menu-bar panel: how this Mac is doing, what can be given back, who holds the memory, the three routes, AI sessions; made-up example values.',
    'route_examples': {'response_milliseconds': [83, 180, 1570], 'total_bytes_per_second': [4200000, 320000, 4200], 'scope': 'Independent illustrative quality levels, not live measurements or simultaneous three-route traffic.'},
    'not_covered': ['Physical clicks', 'System popover presentation', 'Actual app opening or quit'],
    'sources_sha256': {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in
        [root/'Sources/MenuPanel.swift', root/'Sources/PairLink.swift', root/'Sources/Metrics.swift', root/'Sources/SessionSummaryUI.swift', root/'Sources/SessionSummary.swift', root/'Sources/MiniResources.swift', root/'Sources/StatusRenderer.swift', root/'scripts/capture/main.swift']},
    'image_sha256': hashlib.sha256((root/'docs/media/panel.png').read_bytes()).hexdigest()
}
manifest['menubar'] = {
    'version': manifest['panel']['version'], 'recorded_at': manifest['panel']['recorded_at'],
    'method': 'Production StatusRenderer rendered offscreen with the same explicit example model as panel.',
    'width_points': __import__('struct').unpack('>I', (root/'docs/media/menubar.png').read_bytes()[16:20])[0] // 2,
    'coverage': 'Menu bar since 2027-01-02: processor ring and percentage, memory and disk bars, AI sessions working / open, supply voltage on Macs that report it, and the UTC+8 clock. Plain while normal, coloured only when a reading is not. Each part has its own switch.',
    'sources_sha256': {key: value for key, value in manifest['panel']['sources_sha256'].items() if key in ['Sources/StatusRenderer.swift', 'Sources/PairLink.swift', 'Sources/Metrics.swift', 'scripts/capture/main.swift']},
    'image_sha256': hashlib.sha256((root/'docs/media/menubar.png').read_bytes()).hexdigest()
}
path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2)+'\n')
PY
  echo 'Complete offscreen production panel: docs/media/panel.png; existing video retained.'
  exit 0
fi
if [ "${1:-}" = '--diagnosis-only' ]; then
  build/media/capture build/media --diagnosis-only
  cp build/media/diagnosis.png docs/media/diagnosis.png
  python3 - <<'PY'
import datetime, hashlib, json, pathlib, plistlib
root = pathlib.Path('.')
path = root/'docs/media/manifest.json'
manifest = json.loads(path.read_text())
manifest['diagnosis'] = {
    'version': plistlib.loads((root/'Info.plist').read_bytes())['CFBundleShortVersionString'],
    'recorded_at': datetime.datetime.now().astimezone().isoformat(),
    'method': 'Production diagnosis AppKit view rendered offscreen with deterministic sample values.',
    'coverage': 'One-click permitted browser closure and leave-closed advice; no real actions or synthetic clicks.',
    'sources_sha256': {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in
        [root/'Sources/DiagnosticsUI.swift', root/'Sources/ResourceCare.swift', root/'scripts/capture/main.swift']}
}
path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2)+'\n')
PY
  echo 'Diagnosis screenshot: docs/media/diagnosis.png; existing CPU/memory/disk video retained.'
  exit 0
fi
build/media/capture build/media
cp build/media/panel.png build/media/menubar.png build/media/diagnosis.png docs/media/
ffmpeg -hide_banner -loglevel error -y -framerate 1 -i build/media/frames/%03d.png -c:v libx264 -preset slow -crf 20 -pix_fmt yuv420p -r 30 -movflags +faststart docs/media/demo.mp4
ffmpeg -hide_banner -loglevel error -y -i docs/media/demo.mp4 -frames:v 1 -q:v 2 docs/media/demo-poster.jpg
python3 - <<'PY'
import json, pathlib, datetime, hashlib, plistlib
root = pathlib.Path('.')
media = root / 'docs/media'
(media / 'demo.zh.vtt').write_text('''WEBVTT

00:00.000 --> 00:08.000
菜单栏三根竖条是 Mini 的处理器、内存、硬盘，百分比写在条里；右边是 AI 会话和东八区时间。

00:08.000 --> 00:16.000
详情同时显示内存压力和交换空间，占用高不一定代表内存不足。

00:16.000 --> 00:24.000
磁盘详情显示剩余空间；日常点击菜单或按 ⌘R 可立即刷新。
''')
sources = {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in [root/'Sources/App.swift', root/'Sources/Metrics.swift', root/'Sources/PairLink.swift', root/'Sources/MenuPanel.swift', root/'Sources/Diagnostics.swift', root/'Sources/DiagnosticsUI.swift', root/'Sources/ResourceActions.swift', root/'Sources/ResourceCare.swift', root/'Sources/ResourceCareRuntime.swift', root/'Sources/BrowserRecovery.swift', root/'scripts/capture/main.swift']}
version = plistlib.loads((root / 'Info.plist').read_bytes())['CFBundleShortVersionString']
manifest = {'version': version, 'recorded_at': datetime.datetime.now().astimezone().isoformat(),
    'method': 'Production AppKit views rendered offscreen; 24 seconds of real MetricsSampler readings. No synthetic clicks or desktop screen recording.',
    'screenshots': 'Deterministic fixture: CPU 22%, memory 10/16 GiB, disk 180/500 GB free; direct/EasyTier/VPS route examples 83/180/1570ms and 4.2MB/s, 320KB/s, 4.2KB/s. Same production renderer. Video local resources are live samples; peer, AI and connection readings are explicitly labelled examples, not measured simultaneous three-route traffic.',
    'coverage': ['Default menu bar: processor, memory and disk bars with their percentages, AI sessions, and the UTC+8 second clock', 'Panel: three routes with latency and independent throughput in green/yellow/red levels', 'CPU updates at 2-second cadence', 'Memory pressure and swap', 'Disk remaining capacity', 'Operation advice and enabled automatic-care screenshot with deterministic example values'],
    'not_covered': ['Finder installation', 'Actual menu clicks and keyboard actions', 'Actual sleep/wake cycle', 'Actual automated restarts and their outcomes'],
    'sources_sha256': sources, 'raw': 'build/media/frames/', 'samples': 'build/media/samples.json',
    'clips': [{'start':0,'end':8,'topic':'CPU and status item'}, {'start':8,'end':16,'topic':'Memory pressure'}, {'start':16,'end':24,'topic':'Disk remaining capacity'}]}
(media/'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2)+'\n')
PY
echo 'Media: docs/media/'
