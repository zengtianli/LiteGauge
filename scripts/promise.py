#!/usr/bin/env python3
"""轻仪的核心承诺：菜单栏和面板上这台 Mac 的 AI 会话数、内存、磁盘、CPU，跟机器此刻的真实读数对得上；
另一台的读数如果标着“新鲜”，也跟那台此刻的真实读数对得上。

    scripts/promise.py [--self-test]

本人拿轻仪办的事：抬眼看菜单栏就知道这台开着几个 Claude/Codex、内存紧不紧、盘还剩多少（2026-12-08 起
Air 上只开 Air 一组，面板里仍有 Mini）。轻仪自己的数来自 Metrics.swift（Mach 计数）和 Cadence 的
sessions-summary.json；这里不经轻仪、不经 Cadence，另取一份：

- AI 会话：`ps` 里正在跑的 Claude 进程（带终端的算交互会话；去掉后台 daemon、预热备用、带
  --parent-session-id 的子 agent），加上 Codex 进程打开着的 rollout 文件里不是子 agent 的那些（`lsof`）。
  带终端的 Claude + 主 Codex 是下限，再加无终端的 Claude（`claude -p` 一类）是上限；轻仪报的主会话数要落在中间。
- 内存：`vm_stat` 按活动监视器“已使用内存”的口径（匿名页 − 可清除 + 联动 + 压缩器占用），
  `sysctl` 的内存压力等级和交换用量。
- 磁盘：`diskutil info` 的 APFS 容器总量与可用（磁盘工具的口径）。
- CPU：同一秒里 `top -l 2` 的 user+sys。
- 另一台：一次 ssh（BatchMode，8 秒连不上就只核本机），把本文件喂给那台的 /usr/bin/python3 跑同一份采集，
  只回数量；对轻仪 `resources status` / `sessions status` 里那台的读数。

读数一直在动，所以最多三轮、每轮隔 40 秒：某一项只要有一轮对上就算对上，三轮都对不上才算没兑现。
本人在用的那台（不是 Mini）上菜单栏没在跑也算没兑现：读数再对，本人也看不到。

只读：只跑 litegauge 的 status / sessions status / resources status / app status 和上面几个系统命令，
不写文件、不改设置、不启动界面、不推送；进程参数只在内存里判断，不打印。
退出码 0 兑现、1 没兑现、2 判断不了（轻仪命令行读不到、本机系统读数读不到）。最后一行只有数量。
由 ~/Dev/tools/dev/lib/tools/macapp/promise.py 每天和登录后在两台上各跑一次（hosts: all）。
"""
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HOME = Path.home()
PRIMARY = "TianliMac-Mini"
OTHER = {"TianliMac-Mini": ("air", "macbook"), "Tianli-MacBook-Air-M4": ("mini", "macmini")}
ROUNDS, GAP = 3, 40
CPU_TOLERANCE = 25            # 百分点；两边窗口都是 1 秒，但起点差几十毫秒
GiB = 1 << 30
CLI = shutil.which("litegauge") or "/Applications/LiteGauge.app/Contents/MacOS/LiteGauge"
PRESSURE = {1: "normal", 2: "elevated", 4: "critical"}


# ---------- 真实读数（本机直接跑；另一台经 ssh 用 /usr/bin/python3 跑同一段，3.9 能跑） ----------

def _out(cmd, timeout=20):
    try:
        done = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout,
                              env={**os.environ, "LC_ALL": "C"})
        return done.stdout if done.returncode in (0, 1) else None
    except (OSError, subprocess.TimeoutExpired):
        return None


def collect():
    """这台 Mac 此刻的真实读数，只含数量。"""
    errors, r = [], {"host": (_out(["scutil", "--get", "LocalHostName"]) or "").strip()}
    vm = _out(["vm_stat"])
    try:
        page = int(re.search(r"page size of (\d+) bytes", vm).group(1))
        pages = {k.strip().strip('"'): int(v.strip().rstrip("."))
                 for k, v in (line.split(":", 1) for line in vm.splitlines()[1:] if ":" in line)}
        used = pages["Anonymous pages"] - pages["Pages purgeable"] + pages["Pages wired down"] + pages["Pages occupied by compressor"]
        total = int(_out(["sysctl", "-n", "hw.memsize"]).strip())
        level = int(_out(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"]).strip())
        swap = re.search(r"used = ([\d.]+)M", _out(["sysctl", "vm.swapusage"]))
        r["memory"] = {"total": total, "used": max(0, used) * page, "pressure": PRESSURE.get(level, "unknown"),
                       "swap": int(float(swap.group(1)) * (1 << 20)) if swap else None}
    except (AttributeError, KeyError, TypeError, ValueError):
        errors.append("memory")
    try:
        info = plistlib.loads(_out(["diskutil", "info", "-plist", "/System/Volumes/Data"]).encode())
        r["disk"] = {"total": int(info["APFSContainerSize"]), "free": int(info["APFSContainerFree"])}
    except (AttributeError, KeyError, TypeError, ValueError, plistlib.InvalidFileException):
        errors.append("disk")
    r["ai"] = ai_truth(errors)
    r["errors"] = errors
    return r


def ai_truth(errors):
    comm = _out(["ps", "-axo", "pid=,comm="])
    args = _out(["ps", "-axww", "-o", "pid=,tty=,args="])
    if comm is None or args is None:
        errors.append("ps")
        return None
    versions = str((HOME / ".local/share/claude/versions").resolve()) + "/"
    wrapper = str((HOME / ".local/bin/claude").resolve())
    claude = set()
    for line in comm.splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) == 2 and (parts[1] == wrapper or (parts[1].startswith(versions) and "/" not in parts[1][len(versions):])):
            claude.add(parts[0])
    tty_n = bare_n = 0
    for line in args.splitlines():
        parts = line.strip().split(None, 2)
        if len(parts) < 3 or parts[0] not in claude:
            continue
        tokens = parts[2].split()
        if tokens[1:2] == ["daemon"] or "--bg-pty-host" in tokens or "--parent-session-id" in tokens:
            continue
        if "--bg-spare" in tokens:  # 预备进程：被后台会话占用后命令行不变，但有会话登记；没登记的还空着，不算
            bare_n += (HOME / ".claude/sessions" / (parts[0] + ".json")).exists()
            continue
        if parts[1] not in ("??", "-"):
            tty_n += 1
        else:
            bare_n += 1
    codex_main = codex_unsure = 0
    listing = _out(["lsof", "-nP", "-w", "-c", "codex", "-Fn"], timeout=15)
    if listing is None:
        errors.append("lsof")
    else:
        root = str((HOME / ".codex/sessions").resolve()) + "/"
        for path in sorted({l[1:] for l in listing.splitlines()
                            if l.startswith("n" + root) and l.endswith(".jsonl") and "/rollout-" in l}):
            try:
                with open(path, "rb") as f:
                    payload = json.loads(f.readline(256 * 1024)).get("payload") or {}
                source = payload.get("source")
                sub = source.get("subagent") if isinstance(source, dict) else None
                if not (payload.get("parent_thread_id") or sub):
                    codex_main += 1
            except (OSError, ValueError, AttributeError):
                codex_unsure += 1
    return {"claude_tty": tty_n, "claude_bare": bare_n, "codex_main": codex_main, "codex_unsure": codex_unsure,
            "low": tty_n + codex_main, "high": tty_n + bare_n + codex_main + codex_unsure}


def cpu_truth():
    text = _out(["top", "-l", "2", "-s", "1", "-n", "0"], timeout=15) or ""
    found = re.findall(r"CPU usage: ([\d.]+)% user, ([\d.]+)% sys", text)
    return float(found[-1][0]) + float(found[-1][1]) if len(found) >= 2 else None


def remote_truth(alias):
    """另一台的同一份采集；连不上返回 None。"""
    try:
        done = subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "ServerAliveInterval=5",
                               alias, "/usr/bin/python3", "-", "--collect"],
                              input=Path(__file__).read_text(), capture_output=True, text=True, timeout=45)
        return json.loads(done.stdout.strip().splitlines()[-1]) if done.returncode == 0 else None
    except (OSError, ValueError, IndexError, subprocess.TimeoutExpired):
        return None


# ---------- 轻仪给出的结果 ----------

def gauge(*args):
    try:
        done = subprocess.run([CLI, *args, "--json"], capture_output=True, text=True, timeout=30)
        return json.loads(done.stdout)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return None


# ---------- 对 ----------

def near(a, b, tol):
    return a is not None and b is not None and abs(a - b) <= tol


def compare_local(status, sessions, truth, cpu, role):
    """{项: (对上没有, 一句说明)}；None 表示这一轮没法比。"""
    out = {}
    mem, real = (status or {}).get("memory") or {}, truth.get("memory")
    if real and mem:
        tol = max(GiB // 2, real["total"] * 3 // 100)
        ok = near(mem.get("usedBytes"), real["used"], tol) and mem.get("pressureLevel") == real["pressure"]
        ok = ok and (real["swap"] is None or near(mem.get("swapUsedBytes"), real["swap"], 256 << 20))
        out["memory"] = (ok, "内存已用 {:.1f}/{:.1f} GiB，系统 {:.1f}".format(
            (mem.get("usedBytes") or 0) / GiB, real["total"] / GiB, real["used"] / GiB))
    disk, rd = (status or {}).get("disk") or {}, truth.get("disk")
    if rd and disk:
        ok = near(disk.get("availableBytes"), rd["free"], max(2 * 10**9, rd["total"] * 3 // 1000)) \
            and near(disk.get("totalBytes"), rd["total"], rd["total"] // 100)
        out["disk"] = (ok, "磁盘可用 {:.0f} GB，磁盘工具 {:.0f}".format((disk.get("availableBytes") or 0) / 1e9, rd["free"] / 1e9))
    shown = (status or {}).get("cpuPercent")
    if cpu is not None and shown is not None:
        out["cpu"] = (near(shown, cpu, CPU_TOLERANCE), "CPU {:.0f}%，top {:.0f}%".format(shown, cpu))
    out["ai"] = ai_item(((sessions or {}).get("hosts") or {}).get(role), truth.get("ai"), "本机", reachable=True)
    return out


def ai_item(host, ai, who, reachable):
    if ai is None:
        return (None, who + " AI 会话没核成")
    state = (host or {}).get("state")
    if state == "fresh":
        n = host.get("mainSessions")
        ok = n is not None and ai["low"] <= n <= ai["high"]
        rng = str(ai["low"]) if ai["low"] == ai["high"] else "{}–{}".format(ai["low"], ai["high"])
        return (ok, "{} AI 主会话显示 {}，进程 {}".format(who, n, rng))
    if state == "partial":
        n = host.get("knownMainSessions")
        return (n is not None and n <= ai["high"], "{} AI 主会话部分未知（已核 {}，进程上限 {}）".format(who, n, ai["high"]))
    return ((False if reachable else None), "{} AI 显示{}，进程 {}".format(who, {"stale": "过期", "unavailable": "不可用"}.get(state, "无数"), ai["low"]))


def compare_remote(resources, sessions, truth, role):
    who = {"air": "Air", "mini": "Mini"}[role]
    view = (resources or {}).get(role) or {}
    out = {"remote_ai": ai_item(((sessions or {}).get("hosts") or {}).get(role), truth.get("ai"), who, reachable=True)}
    if view.get("state") != "fresh":
        out["remote_res"] = (False, "{} 资源显示{}，但那台连得上".format(who, view.get("state") or "无数"))
        return out
    real, rd = truth.get("memory"), truth.get("disk")
    if real and rd:
        ok = near(view.get("memoryUsedBytes"), real["used"], max(3 * GiB // 2, real["total"] // 10)) \
            and near(view.get("diskFreeBytes"), rd["free"], max(5 * 10**9, rd["total"] // 100))
        out["remote_res"] = (ok, "{} 内存 {:.1f} GiB（那台 {:.1f}）、磁盘可用 {:.0f} GB（那台 {:.0f}）".format(
            who, (view.get("memoryUsedBytes") or 0) / GiB, real["used"] / GiB, (view.get("diskFreeBytes") or 0) / 1e9, rd["free"] / 1e9))
    return out


def fold(rounds):
    """每项取各轮：有一轮对上就对上；有比过但都没对上才算没对上。"""
    items = {}
    for r in rounds:
        for name, (ok, note) in r.items():
            prev = items.get(name)
            if prev is None or prev[0] is not True:
                if ok is True or prev is None or (ok is False and prev[0] is None):
                    items[name] = (ok, note)
    return items


def verdict(items, rounds_run, remote_note, menubar_missing):
    bad = [note for ok, note in items.values() if ok is False]
    if menubar_missing:
        bad.insert(0, "本机菜单栏轻仪没在运行")
    if bad:
        return 1, "{}项对不上（{} 轮）：{}".format(len(bad), rounds_run, "；".join(bad))
    shown = [note for ok, note in items.values() if ok is True]
    if not shown:
        return 2, "一项都没比成"
    tail = "；" + remote_note if remote_note else ""
    return 0, "{} 项都对上：{}{}".format(len(shown), "；".join(shown), tail)


def self_test():
    ai = {"low": 5, "high": 6, "claude_tty": 5, "claude_bare": 1, "codex_main": 0, "codex_unsure": 0}
    real = {"memory": {"total": 16 * GiB, "used": 12 * GiB, "pressure": "normal", "swap": 6 * GiB},
            "disk": {"total": 2 * 10**12, "free": 10**12}, "ai": ai}
    status = {"cpuPercent": 40.0, "memory": {"usedBytes": 12 * GiB + 10**8, "pressureLevel": "normal", "swapUsedBytes": 6 * GiB},
              "disk": {"availableBytes": 10**12 + 10**8, "totalBytes": 2 * 10**12}}
    fresh = lambda n: {"hosts": {"mini": {"state": "fresh", "mainSessions": n}}}
    good = compare_local(status, fresh(5), real, 45.0, "mini")
    cases = [
        ("all match", verdict(good, 1, "", False)[0], 0),
        ("session count within tty..all", compare_local(status, fresh(6), real, 45.0, "mini")["ai"][0], True),
        ("session undercount", compare_local(status, fresh(3), real, 45.0, "mini")["ai"][0], False),
        ("stale summary on a live Mac", compare_local(status, {"hosts": {"mini": {"state": "stale"}}}, real, 45.0, "mini")["ai"][0], False),
        ("partial within bound", compare_local(status, {"hosts": {"mini": {"state": "partial", "knownMainSessions": 4}}}, real, 45.0, "mini")["ai"][0], True),
        ("memory off by 3 GiB", compare_local({**status, "memory": {**status["memory"], "usedBytes": 9 * GiB}}, fresh(5), real, 45.0, "mini")["memory"][0], False),
        ("pressure differs", compare_local({**status, "memory": {**status["memory"], "pressureLevel": "critical"}}, fresh(5), real, 45.0, "mini")["memory"][0], False),
        ("disk off by 50 GB", compare_local({**status, "disk": {"availableBytes": 95 * 10**10, "totalBytes": 2 * 10**12}}, fresh(5), real, 45.0, "mini")["disk"][0], False),
        ("cpu far off", compare_local(status, fresh(5), real, 90.0, "mini")["cpu"][0], False),
        ("one good round is enough", fold([{"ai": (False, "x")}, {"ai": (True, "y")}])["ai"][0], True),
        ("never matched", fold([{"ai": (False, "x")}, {"ai": (None, "y")}])["ai"][0], False),
        ("menubar missing on the Air", verdict(good, 1, "", True)[0], 1),
        ("nothing compared", verdict({"ai": (None, "x")}, 1, "", False)[0], 2),
        ("remote stale while reachable", compare_remote({"air": {"state": "stale"}}, {"hosts": {"air": {"state": "fresh", "mainSessions": 5}}}, real, "air")["remote_res"][0], False),
    ]
    failed = [name for name, got, want in cases if got != want]
    for name, got, want in cases:
        print(("ok   " if got == want else "FAIL ") + "{}: {} (want {})".format(name, got, want))
    print("self-test: {} of {} cases as expected".format(len(cases) - len(failed), len(cases)))
    return 1 if failed else 0


def main(argv):
    if argv == ["--collect"]:
        print(json.dumps(collect()))
        return 0
    if argv == ["--self-test"]:
        return self_test()
    if argv:
        print(__doc__, file=sys.stderr if argv not in (["-h"], ["--help"]) else sys.stdout)
        return 0 if argv in (["-h"], ["--help"]) else 2
    host = (_out(["scutil", "--get", "LocalHostName"]) or "").strip()
    role = "mini" if host == PRIMARY else "air"
    other_role, alias = OTHER.get(host, ("mini" if role == "air" else "air", None))
    app = gauge("app", "status")
    if app is None:
        print("轻仪命令行读不到，没法核对")
        return 2
    menubar_missing = host != PRIMARY and not app.get("running")
    rounds, remote_seen = [], False
    for n in range(ROUNDS):
        if n:
            time.sleep(GAP)
        with ThreadPoolExecutor(4) as pool:
            cpu_f = pool.submit(cpu_truth)
            status_f = pool.submit(gauge, "status")
            far_f = pool.submit(remote_truth, alias) if alias else None
            cpu, status = cpu_f.result(), status_f.result()
            truth, sessions, resources = collect(), gauge("sessions", "status"), gauge("resources", "status")
            far = far_f.result() if far_f else None
        if status is None or sessions is None:
            print("第 {} 轮：轻仪命令行没给出读数".format(n + 1))
            rounds.append({})
            continue
        if truth["errors"] and not truth.get("memory") and not truth.get("disk"):
            print("第 {} 轮：本机系统读数读不到（{}）".format(n + 1, ",".join(truth["errors"])))
            rounds.append({})
            continue
        r = compare_local(status, sessions, truth, cpu, role)
        if far and far.get("ai") is not None:
            remote_seen = True
            r.update(compare_remote(resources, sessions, far, other_role))
        rounds.append(r)
        for name, (ok, note) in r.items():
            print("第 {} 轮 {:<10} {}  {}".format(n + 1, name, {True: "对上", False: "对不上", None: "没比"}[ok], note))
        if all(ok is not False for ok, _ in r.values()) and r:
            break
    items = fold(rounds)
    if not items:
        print("轻仪或本机读数 {} 轮都没读到，没法核对".format(len(rounds)))
        return 2
    remote_note = "" if remote_seen or not alias else "{}连不上，只核了本机".format({"air": "Air", "mini": "Mini"}[other_role])
    code, sentence = verdict(items, len(rounds), remote_note, menubar_missing)
    print(sentence)
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
