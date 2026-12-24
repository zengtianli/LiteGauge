#!/bin/bash
# privacy acceptance: metric/CLI modules have no network/process/defaults APIs; the vendored lifecycle
# modules handle explicit release checks/downloads. Metric samples are never passed to them.
# The app links system frameworks and has no entitlements or usage strings;
# Care policy, 20 results and two normal-session backups per opted-in browser stay in the owner-only support folder.
# Resource collection stays offline; lifecycle updates are explicitly invoked.
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/accept/_build.sh
LIBS="$(otool -L "$EXE" | tail -n +2 | awk '{print $1}' | grep -vE '^/(usr/lib|System/Library)/' || true)"
NET="$(nm -u "$EXE" | grep -iE 'URLSession|NSURLConnection|CFNetwork|nw_connection|_socket$|_connect$|getaddrinfo' || true)"
URLS="$(strings "$EXE" | grep -iE 'https?://' || true)"
ENT="$(codesign -d --entitlements - "$APP" 2>/dev/null | grep -v '^Executable' | grep -c key || true)"
USAGE="$(plutil -p "$APP/Contents/Info.plist" | grep -ci usage || true)"
SRC="$(grep -nE 'URLSession|URLRequest|NSTask|Process\(|UserDefaults|NSWorkspace.shared.open\(URL\(string' Sources/*.swift | grep -vE '^Sources/(App(Lifecycle(UI|CLI)?|Configuration)|ProductLifecycle|PairLink)\.swift:|^Sources/ResourceActions\.swift:[0-9]+: *let child = Process\(\)$' || true)"
# Settings and shortcuts keep the owner's choices in UserDefaults (settings window, 2026-12); they are not metric modules.
# Only their UserDefaults lines are exempt (plus the self-test's child process and its throwaway shortcutSuite in App.swift);
# a network call there still fails.
SRC="$(printf '%s\n' "$SRC" | grep -vE '^Sources/(ProductBasics|ProductBasicsSelfTest|AppShortcuts)\.swift:[0-9]+:.*UserDefaults|^Sources/ProductBasicsSelfTest\.swift:[0-9]+: *let process = Process\(\)|^Sources/App\.swift:[0-9]+:.*UserDefaults.*shortcutSuite' || true)"
# LaneSignal (shared) only reads its own launch arguments (lane_*); SettingsImport starts the system's bsdtar to read a
# local archive, and settings_import_runs_only_bsdtar below checks that it starts nothing else.
SRC="$(printf '%s\n' "$SRC" | grep -vE '^Sources/LaneSignal\.swift:[0-9]+:.*UserDefaults\.standard\.(string|bool)\(forKey: "lane_[a-z]+"\)|^Sources/SettingsImport\.swift:[0-9]+: *let task = Process\(\), pipe = Pipe\(\)$' || true)"
PID="$(pgrep -x LiteGauge | head -1 || true)"
SOCK=-1; [ -n "$PID" ] && SOCK="$( (lsof -a -p "$PID" -i 2>/dev/null || true) | tail -n +2 | wc -l | tr -d ' ')"
FILES="$( (ls -d ~/Library/Preferences/cyou.tianli.litegauge.plist ~/Library/Containers/cyou.tianli.litegauge ~/Library/Application\ Support/LiteGauge 2>/dev/null || true) | wc -l | tr -d ' ')"
python3 - "$LIBS" "$NET" "$URLS" "$ENT" "$USAGE" "$SRC" "$SOCK" "$FILES" <<'PY'
import json, os, re, sys
from pathlib import Path
libs, net, urls, ent, usage, src, sock, files = sys.argv[1:9]
allowed_urls = ("https://api.github.com/repos/", "https://itunes.apple.com/lookup")
bad_urls = [url for url in re.findall(r'https?://[^" )<>]+', urls) if not url.startswith(allowed_urls)]
link_source = Path('Sources/PairLink.swift').read_text()
loopback_guard = all(text in link_source for text in ['["127.0.0.1", "::1", "[::1]"]',
    'c.user == nil, c.password == nil, c.query == nil, c.fragment == nil',
    'completionHandler(nil)', 'options.connectionProxyDictionary = [:]',
    'rest/system/status', 'rest/system/connections', 'parser.shouldResolveExternalEntities = false'])
import_source = Path('Sources/SettingsImport.swift').read_text()
import_starts = re.findall(r'(?:executableURL|launchPath) = (.+?);', import_source)
only_bsdtar = import_source.count('Process()') == 1 and import_starts == ['URL(fileURLWithPath: "/usr/bin/bsdtar")']
checks = {"system_libraries_only": not libs.strip(), "metric_modules_network_confined": not src.strip(),
          "link_api_loopback_only_no_redirect_or_proxy": loopback_guard,
          "settings_import_runs_only_bsdtar": only_bsdtar,
          "embedded_update_urls_whitelisted": not bad_urls,
          "no_entitlements": ent.strip() in ("", "0"), "no_privacy_usage_strings": usage.strip() == "0"}
failed = [k for k, v in checks.items() if not v]
summary = (f"隐私边界 {len(checks)}/{len(checks)} 项通过" + ("（运行实例无网络套接字）" if sock == "0" else "（本机回环统计；不访问外网）" if sock != "-1" else "（无运行实例，未查套接字）")
           if not failed else "隐私检查失败：" + ", ".join(failed))
out = os.environ.get("SOP_OUT_DIR")
if out:
    open(os.path.join(out, "privacy.detail.json"), "w").write(json.dumps({"summary": summary, "checks": checks,
        "findings": {"non_system_libs": libs, "network_symbols": net, "urls": urls, "source_hits": src, "running_sockets": sock,
                     "existing_product_preference_paths": files},
        "scope": "Metric/diagnostic collection uses native libproc, offline. Opt-in automatic care keeps its policy and at most 20 results locally in the owner-only LiteGauge support folder. Memory reclaim (0.5.0) sends one SIGTERM to allowlisted idle system agents of the current user and starts the system's /usr/bin/memory_pressure directly (posix_spawn, fixed arguments, no shell, empty environment). Since 0.5.1 a reclaim also asks unprotected apps to quit through NSRunningApplication.terminate (never forced) and reads the process table and argv locally (sysctl) to find apps hosting claude / codex commands; nothing leaves the machine. OrbStack restart invokes its bundled official CLI without a shell; Shadowrocket restart uses the local OS connection API. Lifecycle update requests can create sockets and UI preferences; metric samples are never uploaded."},
        ensure_ascii=False, indent=2) + "\n")
print(summary); sys.exit(1 if failed else 0)
PY
