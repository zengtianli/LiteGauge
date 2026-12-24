"""LiteGauge on someone else's Mac, from a fresh copy to use: a config for the shared clean_env.py (native mode).

Run with the maintainer's shared tool (not in this repository):
    python3 <macapp>/clean_env.py scripts/accept/clean_env.py [--app PATH]
Record: build/clean-env/report.json; the tool exits 1 when any check fails.

The bundle is build/LiteGauge.app (sop.candidate); after a release, pass --app for the notarized copy. The tool copies it
into a throwaway directory with an empty home, system PATH only, and a sandbox that refuses the maintainer's home,
preferences, keychain, login items, pasteboard, Apple Events and the window server.
  first open   version, help, live CPU / memory / disk, default policy with every automatic action off, no session or
               peer data and a reason instead of an invented number
  import       the same settings as a JSON file, folder, Finder ZIP, Windows ZIP with a GBK name, RAR, 7z and loose
               material: preview changes nothing, --yes imports, another app's file is refused
  updates      with no private channel on this Mac the public GitHub release is read; offline gives a reason
Not here, because they need a person or the window server: the menu-bar item, panel, settings window and drag and drop
(native_ui and --lifecycle-self-test draw those offscreen).
"""
import io
import json
import struct
import subprocess
import zipfile
import zlib
from pathlib import Path

PRODUCT = "cyou.tianli.litegauge"
POLICY = "{home}/Library/Application Support/LiteGauge/care-policy.json"
BROUGHT = ["com.example.Brought", "com.example.tools.*"]


def cli(name, *args, expect=None, exit=0, **extra):
    return {"name": name, "run": ["{exe}", *args, "--json"], "expect": {"ok": True, **(expect or {})}, "exit": exit, **extra}


CONFIG = {
    "app": "build/LiteGauge.app",
    "commands": [
        cli("first.version", "--version", expect={"version": {"$truthy": True}, "build": {"$truthy": True}}, save="version"),
        {"name": "first.help", "run": ["{exe}", "--help"], "json": False, "expect": {"stdout": {"$contains": "litegauge status"}}},
        cli("first.live_readings", "status",
            expect={"cpuPercent": {"$ge": 0}, "memory.totalBytes": {"$gt": 0}, "disk.totalBytes": {"$gt": 0}}),
        cli("first.automatic_actions_off", "care", "status", expect={"policy.enabled": False}, save="care"),
        cli("first.config_status", "config", "status", expect={"sync_enabled": False}),
        {"name": "first.no_sessions_without_source", "run": ["{exe}", "sessions", "status", "--json"], "exit": [0, 1], "save": "sessions"},
        {"name": "first.reads_write_nothing", "run": ["{exe}", "config", "status", "--json"], "expect": {"ok": True}, "save": "again"},
    ],
    "absent": ["{home}/Personal", "{home}/.personal_env", "{home}/.local/bin/litegauge", "{home}/Library/LaunchAgents",
               "{home}/Library/Mobile Documents"],
}


def rar(name, data):
    """A RAR4 archive with one stored member, so the fixture needs no proprietary encoder."""
    def header(kind, flags, fields):
        body = struct.pack("<BHH", kind, flags, 7 + len(fields)) + fields
        return struct.pack("<H", zlib.crc32(body) & 0xffff) + body
    label = name.encode("ascii")
    member = struct.pack("<IIBIIBBHI", len(data), len(data), 3, zlib.crc32(data), 0, 20, 0x30, len(label), 0o100600) + label
    return b"Rar!\x1a\x07\x00" + header(0x73, 0, bytes(6)) + header(0x74, 0x8000, member) + data + header(0x7b, 0, b"")


def fixtures(folder):
    """What a person brings from another Mac, in every shape it arrives in: (kind, path, the member that is recognized)."""
    folder.mkdir(parents=True)
    payload = json.dumps({"version": 1, "product": PRODUCT, "values": {"file.0.protectedApps": BROUGHT}}).encode()
    single = folder / "litegauge-settings.json"
    single.write_bytes(payload)
    directory = folder / "带来的配置"
    directory.mkdir()
    (directory / "设置.json").write_bytes(payload)
    (directory / "说明.md").write_text("not settings")
    finder = folder / "Finder.zip"
    with zipfile.ZipFile(finder, "w") as archive:
        archive.writestr("配置/设置.json", payload)
        archive.writestr("__MACOSX/配置/._设置.json", "resource fork")
        archive.writestr("配置/说明.md", "not settings")
    stream = io.BytesIO()
    with zipfile.ZipFile(stream, "w") as archive:
        archive.writestr("ABCD.json", payload)
    windows = folder / "Windows.zip"
    windows.write_bytes(stream.getvalue().replace(b"ABCD.json", "设置.json".encode("gbk")))
    old = folder / "settings.rar"
    old.write_bytes(rar("settings.json", payload))
    seven = folder / "settings.7z"
    subprocess.run(["/usr/bin/bsdtar", "--format", "7zip", "-cf", str(seven), "-C", str(directory), "设置.json"], check=True, timeout=20)
    return [("json", single, single.name), ("folder", directory, "设置.json"), ("finder_zip", finder, "配置/设置.json"),
            ("gbk_zip", windows, "设置.json"), ("rar", old, "settings.json"), ("seven_zip", seven, "设置.json")]


def steps(ce):
    home, policy = Path(ce.home), Path(str(ce.home)) / "Library/Application Support/LiteGauge/care-policy.json"

    def protected():
        return (json.loads(policy.read_text()) if policy.is_file() else {}).get("protectedApps") or []

    ce.check("first.no_policy_written_by_reading", not policy.exists(), str(policy))
    ce.check("first.sessions_say_unknown", "ok" in (ce.vars.get("sessions") or {}), json.dumps(ce.vars.get("sessions"), ensure_ascii=False)[:300])

    incoming = home / "Documents/incoming"
    for kind, path, member in fixtures(incoming):
        policy.unlink(missing_ok=True)
        ce.run(cli(f"import.{kind}_preview", "config", "import", str(path), "--dry-run",
                   expect={"included": {"$eq": [member]}, "dry_run": True}))
        ce.check(f"import.{kind}_preview_changes_nothing", protected() == [], str(protected()))
        ce.run(cli(f"import.{kind}_applied", "config", "import", str(path), "--yes", expect={"imported": True}))
        ce.check(f"import.{kind}_readback", protected() == BROUGHT, str(protected()))

    # Loose material is added to the list that is there; what is not recognized is named.
    loose = incoming / "散装"
    loose.mkdir()
    (loose / "名单.txt").write_bytes("com.example.Listed\r\n这不是包名\r\n".encode())
    (loose / "care-policy.json").write_text(json.dumps({"enabled": True, "protectedApps": ["com.example.Raw"]}))
    (loose / "照片.pdf").write_bytes(b"unrelated")
    ce.run(cli("import.loose_material", "config", "import", str(loose), "--yes", expect={"imported": True}, save="loose"))
    ce.check("import.loose_material_is_added", set(protected()) == {*BROUGHT, "com.example.Listed", "com.example.Raw"}, str(protected()))
    ce.check("import.loose_material_leaves_switches_alone", json.loads(policy.read_text()).get("enabled") is not True, policy.read_text()[:300])
    ce.check("import.skipped_are_named", set((ce.vars.get("loose") or {}).get("skipped") or []) == {"名单.txt · 2", "照片.pdf"},
             str((ce.vars.get("loose") or {}).get("skipped")))

    before = policy.read_bytes()
    other = incoming / "other.json"
    other.write_text(json.dumps({"version": 1, "product": "com.example.other", "values": {}}))
    ce.run({"name": "import.other_app_refused", "run": ["{exe}", "config", "import", str(other), "--yes", "--json"], "exit": 1,
            "expect": {"ok": False, "error.code": "import_rejected"}})
    ce.check("import.refused_keeps_settings", policy.read_bytes() == before)

    ce.run({"name": "updates.public_github", "run": ["{exe}", "update", "check", "--json"], "timeout": 90, "save": "update",
            "expect": {"ok": True, "source.kind": "github", "source.repository": "zengtianli/LiteGauge", "latest.version": {"$truthy": True}}})
    ce.run({"name": "updates.offline_gives_a_reason", "run": ["{exe}", "update", "check", "--json"], "offline": True, "exit": 1,
            "timeout": 60, "expect": {"ok": False, "error.message": {"$truthy": True}}})
    version = ce.vars.get("version") or {}
    ce.notes["tested_app"] = {"source": str(ce.source), "version": version.get("version"), "build": version.get("build")}
