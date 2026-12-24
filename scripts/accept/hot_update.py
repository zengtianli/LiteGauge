"""Hot-update acceptance (sop.hot_update mode: data): the shipped CLI and a pinned older release, in a throwaway home.

Every run is isolated: CFFIXED_USER_HOME/HOME point at a temporary folder, so the support folder
(~/Library/Application Support/LiteGauge) and the private channel's data/ folder exist only there. Nothing touches the
owner's support folder, iCloud Drive or the network, and no GUI instance starts.

Checks (product_standards.HOT_CHECKS):
  override            the current build takes published thresholds and wording via `data refresh`, and its readers
                      (`status --json`, `link status`) show them without a rebuild.
  malformed_fallback  a malformed publication is rejected (exit 1) and the previous good copy stays byte-identical;
                      a damaged copy in the support folder falls back to the bundled one.
  legacy_client       the published 0.7.1 (24) shell, unpacked from the private channel's own zip, reads the same new
                      wording file from the support folder.
"""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
OUT = Path(os.environ.get("SOP_OUT_DIR", ROOT / "perf" / "acceptance"))
APP_ID = "litegauge"
EXE = Path("Contents/MacOS/LiteGauge")
LEGACY_ZIP = (Path.home() / "Library/Mobile Documents/com~apple~CloudDocs/TianliApps/Updates/cyou.tianli.litegauge/private"
              / "cyou.tianli.litegauge-0.7.1-24-c4ded273cd11.zip")
LEGACY_SHA256 = "c4ded273cd118a8970d3bdebc501a31474b4c3dc8e878b84dff833bc7ae5a9f9"
WORD = "直连·新数据"


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def candidate() -> Path:
    for value in (os.environ.get("SOP_INSTALLED_APP"), os.environ.get("SOP_APP")):
        if value and (Path(value) / EXE).is_file():
            return Path(value)
    built = ROOT / "build" / "LiteGauge.app"
    return built if (built / EXE).is_file() else Path("/Applications/LiteGauge.app")


def detail(summary: str, **fields) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "hot_update.detail.json").write_text(json.dumps({"summary": summary, **fields}, ensure_ascii=False, indent=2) + "\n")
    print(summary)


def exercise(temp: Path, app: Path, legacy_app: Path) -> dict:
    checks, observations = {}, {}

    def runner(binary: Path, home: Path):
        env = {"PATH": "/usr/bin:/bin", "HOME": str(home), "CFFIXED_USER_HOME": str(home)}

        def call(*args, expected=None):
            result = subprocess.run([str(binary), *args], capture_output=True, text=True,
                                    timeout=60, env=env)
            if expected is not None and result.returncode != expected:
                raise RuntimeError(f"{binary.name} {' '.join(args)} exited {result.returncode}: {result.stdout[-400:]} {result.stderr[-400:]}")
            return result
        return call

    # Current shell.
    home = temp / "current-home"
    support = home / "Library/Application Support/LiteGauge"
    feed = home / "Library/Mobile Documents/com~apple~CloudDocs/TianliApps/Updates/cyou.tianli.litegauge/private/data"
    feed.mkdir(parents=True)
    call = runner(app / EXE, home)

    def disk_thresholds():
        disk = json.loads(call("status", "--json").stdout)["disk"]
        return disk["warnAbovePercent"], disk["criticalAtPercent"]

    baseline = disk_thresholds()
    baseline_words = call("link", "status").stdout
    (feed / "thresholds.json").write_text(json.dumps({"schema": 1, "diskWarnPercent": 80, "diskCriticalPercent": 95}))
    # Both language files carry the word, so the check holds whichever UI language the run resolves to.
    for name in ("connection-words.json", "connection-words.en.json"):
        (feed / name).write_text(json.dumps({"direct": WORD}, ensure_ascii=False))
    refreshed = json.loads(call("data", "refresh", "--json", expected=0).stdout)
    results = {r["name"]: r["result"] for r in refreshed["refresh"]}
    after = disk_thresholds()
    after_words = call("link", "status").stdout
    checks["override"] = (baseline == (90, 97) and WORD not in baseline_words
                          and results.get("thresholds.json") == "updated" and results.get("connection-words.json") == "updated"
                          and after == (80, 95) and WORD in after_words)
    good_sha = sha(support / "thresholds.json")
    observations["current"] = {"app": str(app), "exe_sha256": sha(app / EXE), "baseline": baseline, "after": after,
                               "refresh": results, "word_shown": WORD in after_words}

    # A malformed publication is rejected and the good copy stays; a damaged local copy falls back to the bundled one.
    (feed / "thresholds.json").write_text('{"diskWarnPercent": 99, ')
    rejected = call("data", "refresh", "--json")
    rejected_result = {r["name"]: r["result"] for r in json.loads(rejected.stdout)["refresh"]}
    kept = sha(support / "thresholds.json") == good_sha and disk_thresholds() == (80, 95)
    (support / "thresholds.json").write_text("[")
    fallback = disk_thresholds()
    checks["malformed_fallback"] = (rejected.returncode == 1 and rejected_result.get("thresholds.json") == "rejected"
                                    and kept and fallback == (90, 97))
    observations["malformed"] = {"exit_code": rejected.returncode, "result": rejected_result.get("thresholds.json"),
                                 "good_copy_kept": kept, "damaged_local_falls_back_to": fallback}

    # The published 0.7.1 shell reads the same new wording file from its support folder.
    legacy_home = temp / "legacy-home"
    legacy_support = legacy_home / "Library/Application Support/LiteGauge"
    legacy_support.mkdir(parents=True)
    legacy = runner(legacy_app / EXE, legacy_home)
    version = legacy("--version").stdout.strip()
    before = legacy("link", "status").stdout
    shutil.copy2(support / "connection-words.json", legacy_support / "connection-words.json")
    legacy_after = legacy("link", "status").stdout
    checks["legacy_client"] = (version.startswith("LiteGauge 0.7.1") and WORD not in before and WORD in legacy_after
                               and sha(legacy_app / EXE) != sha(app / EXE))
    observations["legacy"] = {"version": version, "exe_sha256": sha(legacy_app / EXE), "word_shown": WORD in legacy_after,
                              "release_zip": LEGACY_ZIP.name, "release_zip_sha256": LEGACY_SHA256}
    return {"app_id": APP_ID, "method": "real_product", "checks": checks, "observations": observations}


def main() -> int:
    if not LEGACY_ZIP.is_file() or sha(LEGACY_ZIP) != LEGACY_SHA256:
        detail(f"缺已发布的旧壳 {LEGACY_ZIP.name}（SHA-256 {LEGACY_SHA256}），在私有渠道 iCloud 目录里恢复后重跑")
        return 78
    app = candidate()
    with tempfile.TemporaryDirectory(prefix="litegauge-hot-") as tmp:
        temp = Path(tmp)
        subprocess.run(["/usr/bin/ditto", "-x", "-k", str(LEGACY_ZIP), str(temp / "legacy")], check=True)
        legacy_app = next((temp / "legacy").rglob("LiteGauge.app"))
        report = exercise(temp, app, legacy_app)
    OUT.mkdir(parents=True, exist_ok=True)
    path = OUT / "hot_update.checks.json"
    path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    passed = all(report["checks"].values())
    detail(("热更新三项通过：" if passed else "热更新未通过：") + json.dumps(report["checks"]), app_id=APP_ID,
           evidence=f"perf/acceptance/{path.name}", evidence_sha256=sha(path))  # 验收在仓库副本里跑，按 ROOT 算会指到仓外
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
