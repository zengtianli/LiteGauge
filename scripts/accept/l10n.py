#!/usr/bin/env python3
"""Bilingual offscreen screenshots for `chapter l10n shots` (sop.localization.shots.command).

Runs the built app's own offscreen self-tests once per language, with -AppleLanguages / -AppleLocale and
APP_LIFECYCLE_LANGUAGE, writing PNGs to perf/acceptance/l10n/<lang>/. Nothing goes on screen, no menu-bar item is
created, the owner's policy is not touched (the self-tests use throwaway stores).

  zh-Hans  --ui-self-test and --lifecycle-self-test must pass every check.
  en       the same runs must pass every check except the ones below, which assert Chinese phrases inside engine
           messages or fixtures and so only hold in Chinese; their behaviour is covered by the Chinese run.
Chapter then OCRs the English screenshots for leftover Chinese.
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "perf/acceptance/l10n"
LOCALES = {"en": "en_US", "zh-Hans": "zh_CN"}
CHINESE_WORDING_ONLY = {
    "advice_lists_apps_to_close_and_protected", "browser_closure_result_leaves_closed", "diagnosis_switch_follows_policy",
    "link_panel_values_and_current_route", "menu_structure", "one_click_displays_all_results_and_deferrals",
    "one_click_names_the_closure", "one_click_needs_no_separate_consent", "over_budget_advice_line",
    "result_lists_closed_and_pending_save_apps", "session_button_accessible", "settings_switch_on_uses_half_memory",
    # --lifecycle-self-test: these compare the shared layer's sync sentence with its Chinese wording.
    "app_follows_final_off", "app_starts_with_sync_off", "back_to_back_switches_never_regress", "command_switch_is_shown_by_the_window",
    "round1_app_follows_off", "round2_app_follows_off", "round3_app_follows_off", "settings_window_offscreen_with_configuration_group",
    "status_keeps_its_fields_and_adds_the_sync_sentence", "status_reports_the_closed_sentence_after_off", "status_reports_the_running_apps_sync_sentence",
}


def app_path() -> Path:
    for value in (os.environ.get("SOP_APP"), os.environ.get("SOP_INSTALLED_APP")):
        if value and Path(value, "Contents/MacOS/LiteGauge").is_file():
            return Path(value)
    built = ROOT / "build/LiteGauge.app"
    if not built.is_dir():
        subprocess.run(["bash", "build.sh"], cwd=ROOT, check=True)
    return built


def report(text: str) -> dict:
    start = text.find("{")
    return json.loads(text[start:]) if start >= 0 else {}


def main() -> int:
    exe = app_path() / "Contents/MacOS/LiteGauge"
    failures = []
    for lang, locale in LOCALES.items():
        out = OUT / lang
        out.mkdir(parents=True, exist_ok=True)
        env = {**os.environ, "APP_LIFECYCLE_LANGUAGE": lang}
        for mode in ("--ui-self-test", "--lifecycle-self-test"):
            run = subprocess.run([str(exe), mode, str(out), "-AppleLanguages", f"({lang})", "-AppleLocale", locale],
                                 cwd=ROOT, env=env, capture_output=True, text=True, timeout=500)
            (out / f"{mode.strip('-')}.log").write_text(run.stdout + run.stderr)
            checks = report(run.stdout).get("checks") or {}
            failed = sorted(k for k, v in checks.items() if v is False)
            allowed = CHINESE_WORDING_ONLY if lang == "en" else set()
            unexpected = [k for k in failed if k not in allowed]
            if not checks or unexpected:
                failures.append(f"{lang} {mode}: " + (", ".join(unexpected) if checks else f"no report (exit {run.returncode})"))
        print(lang, len(list(out.glob("*.png"))), "screenshots")
    for line in failures:
        print("FAIL", line, file=sys.stderr)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
