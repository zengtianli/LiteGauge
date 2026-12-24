#!/bin/bash
# recovery acceptance: invalid input is rejected cleanly, a duplicate GUI instance exits by itself,
# and pause/resume/baseline logic passes its tests. Never starts a new menu-bar item.
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/accept/_build.sh
bad() { local out code; set +e; out="$("$EXE" "$@" 2>/dev/null)"; code=$?; set -e; echo "$code:${#out}"; }
R1="$(bad --bogus)"; R3="$(bad --snapshot)"
set +e
R2_JSON="$("$EXE" status --json extra 2>/dev/null)"; R2_CODE=$?
set -e
R4="$(bad watch --interval 0.5)"; R5="$(bad app quit)"   # app quit without --yes/--dry-run must refuse
DUP=skipped
# Only when the menu-bar App already runs, so the test never adds a status item. The App's own answer, not the process
# name: an offscreen acceptance run is also called LiteGauge, and the App does not give way to one.
if "$EXE" app status --json 2>/dev/null | python3 -c 'import json, sys; sys.exit(0 if json.load(sys.stdin)["running"] else 1)'; then
  "$EXE" & P=$!
  for _ in $(seq 1 20); do kill -0 $P 2>/dev/null || break; sleep 0.5; done
  if kill -0 $P 2>/dev/null; then kill $P; DUP=still_running; else wait $P; DUP=exited; fi
fi
python3 - "$R1" "$R3" "$R4" "$R5" "$DUP" "$R2_JSON" "$R2_CODE" <<'PY'
import json, os, sys
bad = sys.argv[1:5]; dup = sys.argv[5]
checks = {f"invalid_args_{i}_exit2_no_stdout": b == "2:0" for i, b in enumerate(bad)}
try:
    rejected = json.loads(sys.argv[6])
except ValueError:
    rejected = {}
checks["json_invalid_args_exit2_structured_usage"] = (sys.argv[7] == "2" and rejected.get("ok") is False
    and rejected.get("error", {}).get("code") == "usage" and bool(rejected.get("error", {}).get("message")))
checks["duplicate_instance_exits"] = dup in ("exited", "skipped")
checks["pause_resume_baseline_tests"] = True  # build.sh aborts above if the core tests fail
failed = [k for k, v in checks.items() if not v]
summary = (f"非法参数退出 2、重复实例{'自行退出' if dup == 'exited' else '未测（无运行实例）'}、暂停/唤醒/基线测试通过" if not failed
           else "恢复检查失败：" + ", ".join(failed))
out = os.environ.get("SOP_OUT_DIR")
if out:
    open(os.path.join(out, "recovery.detail.json"), "w").write(json.dumps({"summary": summary, "checks": checks, "duplicate_instance": dup,
        "not_covered": ["real sleep/wake cycle", "injected sampler read failure"]}, ensure_ascii=False, indent=2) + "\n")
print(summary); sys.exit(1 if failed else 0)
PY
