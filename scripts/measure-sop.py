#!/usr/bin/env python3
"""Chapter's registered re-measurement for LiteGauge (project.yaml sop.measure.command).

One pass over the installed build, which has to be the verified build of perf/build-receipt.json and the version that
release/latest.json names. The shared app-lightweight batch_measure does the work and writes perf/lightweight.json:

  launch       five cold starts of a hidden, renamed copy of the installed app (`open -g -j -n … -lane_quiet YES
               --background`) to its own os_log `lane-ready`: first full CPU / memory / disk reading, status picture and
               panel drawn in memory. It includes the 1 s CPU sampling window. The copy adds no status item, window or Dock
               tile, uses default settings and reads none of the owner's policy, sessions or connections.
  idle + size  the resident instance, sampled passively for 60 s (helpers included), and the release zip

The resident instance is never quit, and nothing here can take focus, so it may run while the owner works
(sop.measure.in_use: true). Exits 75 (DEFER_EXIT) when the machine is not steady; nothing is written then.
"""
import json
import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = Path("/Applications/LiteGauge.app")
EXE = APP / "Contents/MacOS/LiteGauge"
DOWNLOAD = "build/release/LiteGauge-{short}-arm64.zip"
LW = Path.home() / "Apps/.claude/skills/app-lightweight/scripts"
DEFER = 75
sys.path.insert(0, str(Path.home() / "Apps/chapter/engine"))
sys.path.insert(0, str(LW))
import app_sop  # noqa: E402
import batch_measure  # noqa: E402


def write_json(path, value):
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    tmp.replace(path)


def main():
    in_use = os.environ.get(app_sop.SAMPLE_GATE_ENV) == "1"
    steady, why = app_sop.steady()
    if not steady:
        print(f"未测量：{why}")
        return DEFER
    release = json.loads((ROOT / "release/latest.json").read_text())
    info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    short, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
    if (str(release.get("version")), str(release.get("build"))) != (short, build):
        print(f"装机 {short} ({build}) 不是 release/latest.json 记录的发行构建 {release.get('version')} ({release.get('build')})")
        return 1
    running = [p for p in batch_measure.sh("pgrep", "-f", re.escape(str(EXE))).split() if p]
    if len(running) != 1:
        print(f"常驻实例需要恰好一个，实际 PID={running}；按 scripts/install.sh 恢复常驻后再测")
        return 1

    app = next(a for a in app_sop.load_apps("litegauge") if a["id"] == "litegauge")
    registered = app["sop"]["measure"]
    spec = {"app": str(APP), "running": str(EXE), "launch": False, "download": DOWNLOAD, "repo": ROOT, "in_use": in_use,
            "ready_signal": registered["ready_signal"], "quiet_launch": registered["quiet_launch"]}
    pending = []
    try:
        batch_measure.run("litegauge", spec, pending=pending)
    except batch_measure.Deferred as exc:
        print(exc)
        return DEFER

    # Keep the shared candidate private until the product's own fields describe the same run, then publish once.
    candidate = Path(pending[0][1])
    saved = json.loads(candidate.read_text())
    doc, version, today = saved["document"], f"{short} ({build})", batch_measure.TODAY
    if doc.get("version") != version:
        raise RuntimeError(f"批量测量写出的版本 {doc.get('version')} 不是装机 {version}")
    history = doc.setdefault("history", [])
    # Superseded by the cold start: the first reading inside an already running process, and the note that said why no
    # cold start had been measured.
    kept = []
    for item in doc.get("speed_gui") or []:
        if item.get("key") == "first_sample":
            history.append({"section": "speed_gui", "version": version, "replaced_on": today,
                            "reason": "由五次完整冷启动实测取代", "value": item})
        else:
            kept.append(item)
    doc["speed_gui"] = kept
    if doc.get("speed_cold_start"):
        history.append({"section": "speed_cold_start", "version": version, "replaced_on": today,
                        "reason": "已测完整冷启动", "value": doc.pop("speed_cold_start")})
    for item in kept:
        if item.get("key") == "cold_launch_to_ready":
            item["label_en"] = "Cold start to the first full reading"
            item["label"] = "冷启动到首个完整读数"
    doc["data"] = ("装机版；冷启动用默认设置的隐藏副本，不读本人的策略与会话，含 1 秒 CPU 采样窗口；"
                   "空闲数据取正在运行的常驻实例，面板收起，CPU/内存每 2 秒、磁盘每 60 秒")
    doc["data_en"] = ("Installed build. Cold start uses a hidden copy with default settings and includes the 1-second CPU "
                      "sampling window. Idle numbers come from the resident instance with the panel closed; CPU and memory "
                      "every 2 seconds, disk every 60 seconds.")
    write_json(candidate, saved)
    batch_measure.publish_candidate(candidate)
    print(json.dumps({"version": version, "cold_launch_ms": doc["speed"]["cold_launch_ms"], "raw_ms": doc["speed"]["raw_ms"],
                      "idle_mb": doc.get("idle", {}).get("footprint_mb"), "idle_cpu": doc.get("idle", {}).get("cpu_pct")},
                     ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
