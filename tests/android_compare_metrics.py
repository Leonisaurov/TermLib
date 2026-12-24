#!/usr/bin/env python3
"""Render a fair native-AOT vs conventional-LOVE Android metric comparison.

usage: android_compare_metrics.py <native.json> <conventional.json> <out.md>
Both JSON files come from tests/love_android_emulator.sh on the same emulator
configuration and game.  The script prints a Markdown table and writes it to
<out.md>; it does not fail on performance differences (the functional
assertions are in each run's harness), but it fails if an input is missing.
"""
import json
import sys


def load(path):
    with open(path) as handle:
        return json.load(handle)


def fmt_delta(label, a, b, unit="", lower_is_better=None):
    try:
        an, bn = float(a), float(b)
    except (TypeError, ValueError):
        return "| %s | %s%s | %s%s | n/a |" % (label, a, unit, b, unit)
    if an == 0.0 or bn == 0.0:
        return "| %s | %s%s | %s%s | n/a |" % (label, a, unit, b, unit)
    ratio = bn / an
    if lower_is_better is True:
        better = "native" if an < bn else ("conventional" if bn < an else "equal")
    elif lower_is_better is False:
        better = "native" if an > bn else ("conventional" if bn > an else "equal")
    else:
        better = "n/a"
    return "| %s | %s%s | %s%s | %.2fx (%s) |" % (label, a, unit, b, unit, ratio, better)


def main(argv):
    if len(argv) != 4:
        print(__doc__, file=sys.stderr)
        return 2
    native = load(argv[1])
    conventional = load(argv[2])
    out = argv[3]
    rows = [
        ("APK size", native.get("apk_bytes", 0), conventional.get("apk_bytes", 0), " B", True),
        ("Installed app size", native.get("installed_app_kb", 0), conventional.get("installed_app_kb", 0), " KiB", True),
        ("Cold start (am TotalTime)", native.get("cold_start_am_total_ms", 0), conventional.get("cold_start_am_total_ms", 0), " ms", True),
        ("Warm restart (am TotalTime)", native.get("restart_am_total_ms", 0), conventional.get("restart_am_total_ms", 0), " ms", True),
        ("Average frame time", native.get("avg_frame_ms", 0), conventional.get("avg_frame_ms", 0), " ms", True),
        ("GC heap (collectgarbage count)", native.get("game_gc_kb", 0), conventional.get("game_gc_kb", 0), " KiB", True),
        ("Total PSS", native.get("mem_total_pss_kb", 0), conventional.get("mem_total_pss_kb", 0), " KiB", True),
        ("CPU sample (top)", native.get("cpu_percent", "?"), conventional.get("cpu_percent", "?"), "", None),
        ("Simultaneous touches", native.get("max_simultaneous_touches", 0), conventional.get("max_simultaneous_touches", 0), "", False),
        ("Final score", native.get("final_score", 0), conventional.get("final_score", 0), "", False),
    ]
    lines = [
        "# Native AOT LOVE vs conventional LOVE Android — same game, same emulator",
        "",
        "The same `love_native_android` game, assets, engine 11.5, ABI (x86_64),",
        "Android 14 emulator configuration and debug build mode were used.  The",
        "native APK runs LuaNC AOT code in `liblove.so` (no interpreter); the",
        "reference APK runs the conventional LuaJIT LOVE Android engine with the",
        "same game staged as the embedded `assets/` tree (`assets/main.lua`).",
        "",
        "| Metric | Native AOT (LuaNC) | Conventional (LuaJIT) | Native / conventional |",
        "| --- | --- | --- | --- |",
    ]
    for label, a, b, unit, lower in rows:
        lines.append(fmt_delta(label, a, b, unit, lower))
    lines += [
        "",
        "Functional assertions and screenshots for both runs are in their own",
        "harness outputs (`native-run/`, `conventional-run/`).  Emulator CPU/PSS",
        "are noisy samples and are reported as measured, not as claims of a",
        "general performance win; frame time includes the emulator vsync loop.",
        "",
    ]
    text = "\n".join(lines)
    with open(out, "w") as handle:
        handle.write(text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
