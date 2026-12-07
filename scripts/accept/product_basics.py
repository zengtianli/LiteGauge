#!/usr/bin/env python3
"""Four product basics (sop.accept.product_basics): runs this build's `--product-basics-self-test` and binds its checks.

The self-test works offscreen in throwaway preference domains, policy folders, cloud folder and release channel, and
upgrades an isolated copy of the app; /Applications, the owner's preferences and iCloud Drive are never touched.
Writes the original checks (perf/acceptance/product-basics.json) and $SOP_OUT_DIR/product_basics.detail.json in the
shape Chapter's product_basics.evidence_issues reads.
"""
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REPO = Path(os.environ.get("SOP_SOURCE_REPO") or ROOT).resolve()
OUT = Path(os.environ.get("SOP_OUT_DIR") or REPO / "perf/acceptance").resolve()
FEATURES = ("settings", "shortcuts", "icloud", "updates")


def app_path() -> Path:
    for value in (os.environ.get("SOP_INSTALLED_APP"), os.environ.get("SOP_APP")):
        if value and Path(value, "Contents/MacOS/LiteGauge").is_file():
            return Path(value)
    built = ROOT / "build/LiteGauge.app"
    return built if built.is_dir() else Path("/Applications/LiteGauge.app")


def main() -> int:
    spec = json.loads(os.environ.get("SOP_PRODUCT_BASICS_SPEC") or "{}")
    app_id = os.environ.get("SOP_APP_ID") or spec.get("app_id") or "litegauge"
    digest = spec.get("digest")
    app = app_path()
    with tempfile.TemporaryDirectory(prefix="litegauge-basics-") as tmp:
        run = subprocess.run([str(app / "Contents/MacOS/LiteGauge"), "--product-basics-self-test", tmp],
                             capture_output=True, text=True, timeout=600)
        raw_path = Path(tmp) / "product-basics.raw.json"
        raw = json.loads(raw_path.read_text()) if raw_path.is_file() else {"passed": False, "checks": {}}
    checks = raw.get("checks") or {}
    original = {"schema_version": 1, "app_id": app_id, "spec_digest": digest, "checks": checks,
                "app": str(app), "coverage": raw.get("coverage"), "upgrade": raw.get("upgrade"), "ui_state": raw.get("ui_state"),
                "self_test_exit": run.returncode}
    OUT.mkdir(parents=True, exist_ok=True)
    evidence = OUT / "product-basics.json"
    evidence.write_text(json.dumps(original, ensure_ascii=False, indent=2) + "\n")
    sha = hashlib.sha256(evidence.read_bytes()).hexdigest()
    relative = os.path.relpath(evidence, REPO)
    features = {}
    for key in FEATURES:
        names = sorted(k for k in checks if k.startswith(key + "."))
        ok = bool(names) and all(checks[k] is True for k in names)
        features[key] = {"result": "passed" if ok else "failed", "method": "real_product", "evidence": relative,
                         "evidence_sha256": sha, "checks": names}
    passed = run.returncode == 0 and all(f["result"] == "passed" for f in features.values())
    failed = sorted(k for k, v in checks.items() if v is not True)
    summary = ("基础四项真实验收通过：" if passed else "基础四项未通过：") + f"{sum(v is True for v in checks.values())}/{len(checks)} 项" \
        + ("" if passed else "；未过 " + "、".join(failed))
    detail = {"schema_version": 1, "app_id": app_id, "spec_digest": digest, "summary": summary, "features": features}
    (OUT / "product_basics.detail.json").write_text(json.dumps(detail, ensure_ascii=False, indent=2) + "\n")
    print(summary)
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
