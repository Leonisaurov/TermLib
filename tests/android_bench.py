#!/usr/bin/env python3
"""Repeated Android benchmark runner for the LÖVE Native fixture.

Drives one or more debug APKs (for example native AOT LuaNC and conventional
LOVE LuaJIT) through repeated alternating runs on an Android emulator or
physical device.  Every run:

  * installs the exact APK bytes, clears app data, writes bench.mode via
    adb run-as (debug build), and records the APK SHA-256;
  * measures cold `am start -W` startup;
  * runs the fixture's representative workloads (sprites/batches,
    canvas+shader, streaming audio, Box2D physics, save I/O, coroutines,
    pure Lua logic) until TERMLIB_ANDROID BENCH DONE;
  * captures the app's frame percentiles, CPU/frame + equivalent CPU FPS,
    Lua logic ops/s, GC/PSS/RSS, physics/save/coroutine counters, cleanup
    and external dumpsys meminfo/top samples;
  * measures warm HOME->launch resume time; and
  * stops the app before the next run, writing per-run JSON/logs and a
    summary benchmark.json / benchmark.md plus device/APK provenance.

The script never labels emulator evidence as physical-device evidence: the
device properties are recorded and `device_kind` is emulator or physical.
No performance claim is made by the script itself; it only records raw
measurements for the run supplied.

usage:
  tests/android_bench.py --apk native=/path/native.apk \
      [--apk conventional=/path/conventional.apk] \
      --workdir DIR [--runs 3] [--warmups 1] [--seconds 15]
      [--serial SERIAL] [--application-id ID] [--adb-root]

Requires: adb, a booted debuggable/rooted target for bench.mode writes
(debug-signed APKs are debuggable), Python 3.
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import shlex
import statistics
import subprocess
import sys
import time
from pathlib import Path

COMPONENT_SUFFIX = "/org.love2d.android.GameActivity"
DEFAULT_APP_ID = "org.termlib.love_android_test"
IDENTITY = "termlib_love_android_test"
SAVE_REL = "files/save/" + IDENTITY

METRIC_KEYS = [
    "run_ms", "frames", "fps", "avg_ms", "median_ms", "p95_ms", "p99_ms", "max_ms",
    "gc_start_kb", "gc_peak_kb", "gc_end_kb", "cleanup_gc_kb",
    "cpu_ms", "cpu_ms_per_frame", "cpu_equiv_fps",
    "pss_kb", "rss_kb", "peak_pss_kb", "peak_rss_kb",
    "lua_logic_ms", "lua_logic_ops_s",
    "physics_steps", "physics_bodies",
    "save_writes", "save_reads", "save_bytes", "save_ms",
    "coroutine_pool", "coroutine_yields", "coroutine_done",
    "music_tell", "cleanup_ms",
]


class AdbError(RuntimeError):
    pass


class Adb:
    def __init__(self, serial=None):
        self.prefix = ["adb"]
        if serial:
            self.prefix += ["-s", serial]

    def run(self, args, timeout=120, check=False, text=True):
        proc = subprocess.run(
            self.prefix + args,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            timeout=timeout,
            text=text,
        )
        out = proc.stdout if text else proc.stdout.decode("utf-8", "replace")
        if check and proc.returncode != 0:
            raise AdbError("adb %s failed (%d): %s" % (" ".join(args), proc.returncode, out[-2000:]))
        return proc.returncode, out

    def shell(self, command, timeout=120, check=False):
        return self.run(["shell", command], timeout=timeout, check=check)

    def shell_out(self, command, timeout=120):
        rc, out = self.shell(command, timeout=timeout)
        return out.replace("\r", "").strip()

    def getprop(self, name):
        return self.shell_out("getprop %s" % shlex.quote(name), timeout=20)

    def wait_device(self, timeout=120):
        deadline = time.time() + timeout
        while time.time() < deadline:
            rc, out = self.run(["wait-for-device"], timeout=10)
            if rc == 0:
                break
            time.sleep(1)
        rc, state = self.run(["get-state"], timeout=20)
        if rc != 0 or "device" not in state:
            raise AdbError("no Android device/emulator available: %s" % state.strip())


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_kv_line(line):
    values = {}
    for token in line.split():
        if "=" in token:
            key, value = token.split("=", 1)
            values[key] = value
    return values


def field_float(fields, key, default=0.0):
    try:
        return float(fields.get(key, default))
    except (TypeError, ValueError):
        return default


def field_int(fields, key, default=0):
    try:
        return int(float(fields.get(key, default)))
    except (TypeError, ValueError):
        return default


def parse_am_start(output):
    result = {}
    status = re.search(r"Status:\s*(\S+)", output)
    result["status"] = status.group(1) if status else "unknown"
    for key in ("TotalTime", "ThisTime", "WaitTime", "LaunchState"):
        m = re.search(r"^\s*%s:\s*([^\r\n]+)" % key, output, re.M)
        if m:
            result[key.lower()] = m.group(1).strip()
    for key, slug in (("TotalTime", "total_time"), ("ThisTime", "this_time"),
                      ("WaitTime", "wait_time")):
        m = re.search(r"^\s*%s:\s*([^\r\n]+)" % key, output, re.M)
        if m:
            result[slug] = m.group(1).strip()
        m = re.search(r"^\s*%s:\s*(\d+)" % key, output, re.M)
        if m:
            result[slug + "_ms"] = int(m.group(1))
    return result


def parse_meminfo(text):
    out = {}
    m = re.search(r"TOTAL\s+PSS:\s*(\d+)", text)
    if not m:
        m = re.search(r"^\s*TOTAL\s+(\d+)\s", text, re.M)
    if m:
        out["meminfo_total_pss_kb"] = int(m.group(1))
    m = re.search(r"TOTAL\s+RSS:\s*(\d+)", text)
    if m:
        out["meminfo_total_rss_kb"] = int(m.group(1))
    m = re.search(r"App Summary[\s\S]*?TOTAL\s+PSS:\s*(\d+)", text)
    if m:
        out.setdefault("meminfo_total_pss_kb", int(m.group(1)))
    return out


def parse_top_cpu(text, pid):
    for line in text.splitlines():
        if re.match(r"^\s*%s\s+" % re.escape(str(pid)), line):
            cols = line.split()
            pct = [c for c in cols if c.endswith("%")]
            if pct:
                try:
                    return float(pct[0].rstrip("%"))
                except ValueError:
                    pass
    return 0.0


def device_provenance(adb):
    props = {}
    for key in (
        "ro.product.manufacturer", "ro.product.model", "ro.product.device",
        "ro.product.brand", "ro.product.name", "ro.product.cpu.abi",
        "ro.build.version.release", "ro.build.version.sdk",
        "ro.build.fingerprint", "ro.hardware", "ro.kernel.qemu",
        "ro.boot.qemu", "ro.build.characteristics",
    ):
        props[key] = adb.getprop(key)
    qemu = props.get("ro.kernel.qemu") == "1" or props.get("ro.boot.qemu") == "1"
    hw = (props.get("ro.hardware") or "").lower()
    model = (props.get("ro.product.model") or "").lower()
    kind = "emulator" if qemu or "ranchu" in hw or "goldfish" in hw or "emulator" in model else "physical"
    screen = adb.shell_out("wm size 2>/dev/null | tail -1")
    density = adb.shell_out("wm density 2>/dev/null | tail -1")
    props["wm_size"] = screen
    props["wm_density"] = density
    props["device_kind"] = kind
    props["serial"] = adb.getprop("ro.serialno") or adb.shell_out("getprop ro.boot.serialno")
    return props


def read_thermal(adb):
    script = (
        "for z in /sys/class/thermal/thermal_zone*/temp; do "
        "[ -r \"$z\" ] || continue; "
        "v=$(cat \"$z\" 2>/dev/null); t=$(cat \"${z%/temp}/type\" 2>/dev/null); "
        "echo \"${z%/temp} ${t:-unknown} $v\"; done"
    )
    rc, out = adb.shell(script, timeout=20)
    zones = []
    if rc == 0:
        for line in out.replace("\r", "").splitlines():
            parts = line.strip().split()
            if len(parts) >= 3:
                try:
                    zones.append({"zone": parts[0], "type": parts[1], "temp_raw": float(parts[2])})
                except ValueError:
                    pass
    return zones


def apk_provenance(path):
    p = Path(path).resolve()
    info = {
        "path": str(p),
        "filename": p.name,
        "bytes": p.stat().st_size,
        "sha256": sha256_file(p),
    }
    meta = p.parent / "love-android.json"
    if meta.exists():
        try:
            info["love-android.json"] = json.loads(meta.read_text())
        except Exception as exc:  # keep raw provenance if malformed
            info["love-android.json_error"] = str(exc)
    return info


def run_cmd(adb, args, timeout=120):
    rc, out = adb.run(args, timeout=timeout)
    return rc, out.replace("\r", "")


def ensure_installed(adb, app_id, apk_info, state):
    if state.get("apk_sha") != apk_info["sha256"]:
        adb.run(["uninstall", app_id], timeout=60)
        rc, out = adb.run(["install", "-r", apk_info["path"]], timeout=240)
        if rc != 0 or "Success" not in out:
            raise AdbError("adb install failed for %s: %s" % (apk_info["path"], out[-2000:]))
        state["apk_sha"] = apk_info["sha256"]
    # Clean app data every run for a reproducible cold start.
    adb.shell("pm clear %s" % shlex.quote(app_id), timeout=60)


def write_bench_mode(adb, app_id, config, use_adb_root):
    inner = (
        "mkdir -p %s && printf 'seconds=%s\\nwarmup=%s\\nautoquit=%s\\nhold=%s\\n' "
        "> %s/bench.mode && rm -f %s/bench_result.txt %s/bench_save.txt"
        % (
            SAVE_REL, config["seconds"], config["warmup"],
            config["autoquit"], config["hold"],
            SAVE_REL, SAVE_REL, SAVE_REL,
        )
    )
    rc, out = adb.shell("run-as %s sh -c %s" % (shlex.quote(app_id), shlex.quote(inner)), timeout=30)
    if rc == 0:
        return "run-as"
    if use_adb_root:
        adb.run(["root"], timeout=30)
        time.sleep(1)
        adb.run(["wait-for-device"], timeout=30)
        root_inner = (
            "mkdir -p /data/data/%s/%s && chown -R $(stat -c %%u:%%g /data/data/%s) /data/data/%s/%s 2>/dev/null || true; "
            "printf 'seconds=%s\\nwarmup=%s\\nautoquit=%s\\nhold=%s\\n' > /data/data/%s/%s/bench.mode && "
            "chown $(stat -c %%u:%%g /data/data/%s) /data/data/%s/%s/bench.mode 2>/dev/null || true; "
            "rm -f /data/data/%s/%s/bench_result.txt /data/data/%s/%s/bench_save.txt"
            % (
                app_id, SAVE_REL, app_id, app_id, SAVE_REL,
                config["seconds"], config["warmup"], config["autoquit"], config["hold"],
                app_id, SAVE_REL, app_id, app_id, SAVE_REL, app_id, SAVE_REL, app_id, SAVE_REL,
            )
        )
        rc2, out2 = adb.shell(root_inner, timeout=30)
        if rc2 == 0:
            return "adb-root"
        raise AdbError("cannot write bench.mode via run-as or root: %s | %s" % (out, out2))
    raise AdbError(
        "cannot write bench.mode via run-as (debug build required): %s; "
        "pass --adb-root for a rootable emulator" % out.strip()
    )


def fetch_app_text(adb, app_id, relative, use_adb_root):
    rc, out = adb.shell("run-as %s cat %s/%s" % (shlex.quote(app_id), SAVE_REL, shlex.quote(relative)), timeout=30)
    if rc == 0 and out.strip():
        return out.replace("\r", "")
    if use_adb_root:
        rc2, out2 = adb.shell("cat /data/data/%s/%s/%s" % (app_id, SAVE_REL, shlex.quote(relative)), timeout=30)
        if rc2 == 0:
            return out2.replace("\r", "")
    return ""


def installed_size_kb(adb, app_id):
    out = adb.shell_out("pm path %s 2>/dev/null" % shlex.quote(app_id))
    m = re.search(r"package:(.+\.apk)", out)
    if not m:
        return 0
    path = m.group(1)
    parent = os.path.dirname(path)
    size = adb.shell_out("du -sk %s 2>/dev/null | awk '{print $1}'" % shlex.quote(parent))
    try:
        return int(size.split()[0])
    except Exception:
        return 0


def parse_logcat(log_text):
    lines = []
    for line in log_text.splitlines():
        if "TERMLIB_ANDROID BENCH" in line:
            idx = line.find("TERMLIB_ANDROID BENCH")
            lines.append(line[idx:])
    return lines


def run_once(adb, app_id, label, apk_info, config, workdir, run_index, use_adb_root):
    global_state = {"apk_sha": None}
    # State passed by caller to avoid reinstalling same APK across runs is
    # handled in main; this call assumes install/clear is done there.
    logcat_path = workdir / ("logcat-%s-run%d.txt" % (label, run_index))
    result = {
        "label": label,
        "run": run_index,
        "apk": apk_info,
        "application_id": app_id,
        "started_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    }

    thermal_before = read_thermal(adb)
    adb.run(["logcat", "-c"], timeout=30)
    component = app_id + COMPONENT_SUFFIX

    # Cold start.
    rc, start_out = adb.run(["shell", "am", "start", "-W", "-n", component], timeout=120)
    start_info = parse_am_start(start_out)
    result["cold_start"] = start_info
    result["cold_start_output"] = start_out.strip()
    if start_info.get("status") != "ok":
        result["error"] = "am start failed: %s" % start_out.strip()[-1000:]
        (workdir / ("run-%s-%d.json" % (label, run_index))).write_text(json.dumps(result, indent=2) + "\n")
        return result

    pid = adb.shell_out("pidof %s 2>/dev/null | awk '{print $1}'" % shlex.quote(app_id))
    result["pid"] = pid

    timeout = config["warmup"] + config["seconds"] + 90
    deadline = time.time() + timeout
    done_line = None
    window_line = None
    sample_lines = []
    start_line = None
    log_text = ""
    while time.time() < deadline:
        rc, raw_log = adb.run(["logcat", "-d", "-v", "time"], timeout=30)
        log_text = raw_log.replace("\r", "")
        markers = parse_logcat(log_text)
        for line in markers:
            if " START " in line and start_line is None:
                start_line = line
            elif " WINDOW " in line and window_line is None:
                window_line = line
            elif " SAMPLE " in line:
                if line not in sample_lines:
                    sample_lines.append(line)
            elif " DONE " in line:
                done_line = line
        # Fail fast if the process disappeared before DONE.
        if done_line is None and pid:
            cur = adb.shell_out("pidof %s 2>/dev/null | awk '{print $1}'" % shlex.quote(app_id))
            if not cur:
                break
        if done_line is not None:
            break
        time.sleep(0.7)

    logcat_path.write_text(log_text)
    result["start_marker"] = start_line
    result["window_marker"] = window_line
    result["sample_markers"] = sample_lines
    result["logcat"] = str(logcat_path)
    result["done_marker"] = done_line
    if done_line is None:
        crash = [l for l in log_text.splitlines()
                 if any(x in l for x in ("FATAL EXCEPTION", "Fatal signal", "AndroidRuntime", "SIGSEGV"))]
        result["error"] = "benchmark did not reach DONE within %ss; crash markers: %s" % (
            timeout, " | ".join(crash[-5:]) or "none")
        return result

    done_fields = parse_kv_line(done_line.split(" DONE ", 1)[1])
    result["metrics"] = {k: field_float(done_fields, k) for k in METRIC_KEYS}
    result["metrics_raw"] = done_fields
    result["result_file"] = fetch_app_text(adb, app_id, "bench_result.txt", use_adb_root).strip()

    # External memory/top sample while the app is alive after DONE.
    pid_now = adb.shell_out("pidof %s 2>/dev/null | awk '{print $1}'" % shlex.quote(app_id))
    result["pid_after"] = pid_now
    if pid_now:
        rc, meminfo = adb.shell("dumpsys meminfo %s" % shlex.quote(app_id), timeout=30)
        result["meminfo"] = parse_meminfo(meminfo.replace("\r", ""))
        rc, topout = adb.shell("top -b -n 1 -p %s" % shlex.quote(pid_now), timeout=30)
        result["top_cpu_percent"] = parse_top_cpu(topout.replace("\r", ""), pid_now)
        rc, stat = adb.shell("cat /proc/%s/stat" % shlex.quote(pid_now), timeout=20)
        result["proc_stat_after"] = stat.replace("\r", "").strip()
    result["installed_size_kb"] = installed_size_kb(adb, app_id)

    # Warm launch/resume after HOME (same process if Android keeps it).
    adb.shell("input keyevent KEYCODE_HOME", timeout=20)
    time.sleep(1.0)
    pid_before_warm = adb.shell_out("pidof %s 2>/dev/null | awk '{print $1}'" % shlex.quote(app_id))
    rc, warm_out = adb.run(["shell", "am", "start", "-W", "-n", component], timeout=120)
    result["warm_resume"] = parse_am_start(warm_out)
    result["warm_resume_output"] = warm_out.strip()
    result["warm_resume_pid_before"] = pid_before_warm
    result["warm_resume_pid_after"] = adb.shell_out(
        "pidof %s 2>/dev/null | awk '{print $1}'" % shlex.quote(app_id))
    time.sleep(0.5)
    thermal_after = read_thermal(adb)
    result["thermal_before"] = thermal_before
    result["thermal_after"] = thermal_after
    if thermal_before or thermal_after:
        temps = [z["temp_raw"] for z in thermal_before + thermal_after]
        result["thermal_max_raw"] = max(temps) if temps else None
    else:
        result["thermal_max_raw"] = None

    adb.shell("am force-stop %s" % shlex.quote(app_id), timeout=30)
    result["finished_at"] = datetime.datetime.now(datetime.timezone.utc).isoformat()

    # Functional workload sanity checks (not performance verdicts).
    checks = {
        "done": True,
        "frames_gt_0": result["metrics"]["frames"] > 0,
        "physics_steps_gt_0": result["metrics"]["physics_steps"] > 0,
        "save_reads_gt_0": result["metrics"]["save_reads"] > 0,
        "coroutine_yields_gt_0": result["metrics"]["coroutine_yields"] > 0,
        "music_tell_gt_0": result["metrics"]["music_tell"] > 0.05,
        "cpu_ms_gt_0": result["metrics"]["cpu_ms"] > 0,
        "lua_logic_ops_gt_0": result["metrics"]["lua_logic_ops_s"] > 0,
    }
    result["workload_checks"] = checks
    if not all(checks.values()):
        result["error"] = "workload checks failed: " + ", ".join(k for k, v in checks.items() if not v)
    return result


def summarize_runs(all_runs):
    grouped = {}
    for run in all_runs:
        grouped.setdefault(run["label"], []).append(run)
    summary = {}
    for label, runs in grouped.items():
        measured = [r for r in runs if r.get("type", "measured") == "measured" and "metrics" in r]
        warmups = [r for r in runs if r.get("type") == "warmup"]
        summary[label] = {
            "runs": len(measured),
            "warmups": len(warmups),
            "errors": [r.get("error") for r in runs if r.get("error")],
            "median": {},
            "min": {},
            "max": {},
            "per_run": measured,
        }
        if not measured:
            continue
        keys = set()
        for r in measured:
            keys.update(r["metrics"].keys())
        for key in sorted(keys):
            vals = [r["metrics"][key] for r in measured if key in r["metrics"]]
            if vals:
                summary[label]["median"][key] = statistics.median(vals)
                summary[label]["min"][key] = min(vals)
                summary[label]["max"][key] = max(vals)
        for field in ("cold_start_ms", "warm_resume_ms"):
            vals = []
            for r in measured:
                if field == "cold_start_ms":
                    v = r.get("cold_start", {}).get("total_time_ms")
                else:
                    v = r.get("warm_resume", {}).get("total_time_ms")
                if v is not None:
                    vals.append(v)
            if vals:
                summary[label]["median"][field] = statistics.median(vals)
                summary[label]["min"][field] = min(vals)
                summary[label]["max"][field] = max(vals)
        vals = [r.get("installed_size_kb", 0) for r in measured if r.get("installed_size_kb")]
        if vals:
            summary[label]["median"]["installed_size_kb"] = statistics.median(vals)
            summary[label]["min"]["installed_size_kb"] = min(vals)
            summary[label]["max"]["installed_size_kb"] = max(vals)
        # External memory values too.
        for key in ("meminfo_total_pss_kb", "meminfo_total_rss_kb"):
            vals = [r.get("meminfo", {}).get(key, 0) for r in measured if r.get("meminfo", {}).get(key, 0)]
            if vals:
                summary[label]["median"][key] = statistics.median(vals)
                summary[label]["min"][key] = min(vals)
                summary[label]["max"][key] = max(vals)
    return summary


def render_markdown(meta, summary):
    kind = meta["device"]["device_kind"]
    lines = [
        "# LÖVE Native Android benchmark",
        "",
        "- Date (UTC): %s" % meta["generated_at"],
        "- Device kind: **%s** (%s %s, Android %s / API %s, %s)" % (
            kind, meta["device"].get("ro.product.manufacturer", "?"),
            meta["device"].get("ro.product.model", "?"),
            meta["device"].get("ro.build.version.release", "?"),
            meta["device"].get("ro.build.version.sdk", "?"),
            meta["device"].get("ro.product.cpu.abi", "?")),
        "- Device fingerprint: `%s`" % meta["device"].get("ro.build.fingerprint", "?"),
        "- Methodology: %d warmup run(s) discarded, %d measured repeating run(s), alternating APK order; "
        "fresh app data per run; emulator and physical results are separate." % (
            meta["config"]["warmups"], meta["config"]["runs"]),
        "- Workload: sprites/batches, canvas+shader, streaming audio, Box2D physics, save file I/O, "
        "coroutines (including JNI-backed LÖVE calls), pure Lua logic, cleanup.",
        "",
        "| Metric (median of measured runs) | " + " | ".join(summary.keys()) + " |",
        "| --- | " + " | ".join(["---" for _ in summary]) + " |",
    ]
    labels = list(summary.keys())
    rows = [
        ("APK bytes", None, " B"),
        ("Installed app KiB", None, " KiB"),
        ("Cold start (am TotalTime)", "cold_start_ms", " ms"),
        ("Warm HOME resume (am TotalTime)", "warm_resume_ms", " ms"),
        ("Frames", "frames", ""),
        ("FPS (measured window)", "fps", ""),
        ("Average frame", "avg_ms", " ms"),
        ("Median frame", "median_ms", " ms"),
        ("p95 frame", "p95_ms", " ms"),
        ("p99 frame", "p99_ms", " ms"),
        ("Max frame", "max_ms", " ms"),
        ("CPU total in window", "cpu_ms", " ms"),
        ("CPU / frame", "cpu_ms_per_frame", " ms"),
        ("Equivalent CPU-only FPS", "cpu_equiv_fps", ""),
        ("Pure Lua logic", "lua_logic_ops_s", " ops/s"),
        ("GC start", "gc_start_kb", " KiB"),
        ("GC peak", "gc_peak_kb", " KiB"),
        ("GC end", "gc_end_kb", " KiB"),
        ("PSS (app /proc)", "pss_kb", " KiB"),
        ("RSS (app /proc)", "rss_kb", " KiB"),
        ("PSS (dumpsys meminfo)", "meminfo_total_pss_kb", " KiB"),
        ("RSS (dumpsys meminfo)", "meminfo_total_rss_kb", " KiB"),
        ("Physics steps", "physics_steps", ""),
        ("Save reads", "save_reads", ""),
        ("Coroutine yields", "coroutine_yields", ""),
        ("Cleanup GC after release", "cleanup_gc_kb", " KiB"),
        ("Cleanup time", "cleanup_ms", " ms"),
    ]
    for label, key, unit in rows:
        cells = []
        for name in labels:
            if key is None:
                if label.startswith("APK"):
                    apk = summary[name].get("apk", {})
                    val = apk.get("bytes", "?")
                else:
                    val = summary[name]["median"].get("installed_size_kb", "?")
            else:
                val = summary[name]["median"].get(key, "?")
            if isinstance(val, float):
                if abs(val - round(val)) < 1e-9:
                    cells.append("%d%s" % (int(round(val)), unit))
                else:
                    cells.append("%.3f%s" % (val, unit))
            else:
                cells.append("%s%s" % (val, unit))
        lines.append("| %s | %s |" % (label, " | ".join(cells)))
    lines += [
        "",
        "Notes:",
        "- `cpu_ms` and `cpu_ms_per_frame` come from `/proc/self/stat` utime+stime deltas "
        "around the measured window (Android USER_HZ=100), so `cpu_equiv_fps` is the "
        "CPU-bound frame rate (1000 / cpu_ms_per_frame), independent of GPU/vsync.",
        "- Frame times are wall-clock update-to-update intervals in the measured window and "
        "include the emulator/device vsync and present path.",
        "- PSS/RSS are recorded both by the app (`/proc/self/smaps_rollup` or status) and "
        "externally by `dumpsys meminfo`; `meminfo` is authoritative if both differ.",
        "- No performance verdict is inferred here; raw per-run JSON and logcat are in the "
        "work directory. Emulator runs are not physical-device results.",
        "",
    ]
    if meta["device"]["device_kind"] != "physical":
        lines.insert(2, "> **Emulator result — not a physical-device measurement.**")
        lines.insert(3, "")
    else:
        lines.insert(2, "> **Physical-device run** (attach the device logcat/provenance with this result).")
        lines.insert(3, "")
    return "\n".join(lines)


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--apk", action="append", required=True,
                        help="LABEL=/path/to/debug.apk (repeatable; alternate order)")
    parser.add_argument("--workdir", required=True)
    parser.add_argument("--application-id", default=None)
    parser.add_argument("--serial", default=None)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--warmups", type=int, default=1)
    parser.add_argument("--seconds", type=float, default=12.0)
    parser.add_argument("--warmup", type=float, default=2.0)
    parser.add_argument("--autoquit", type=int, default=0)
    parser.add_argument("--hold", type=float, default=2.0)
    parser.add_argument("--adb-root", action="store_true",
                        help="allow adb root fallback for writing bench.mode on an emulator")
    args = parser.parse_args(argv)

    if args.runs < 1:
        parser.error("--runs must be >= 1")
    apks = {}
    order = []
    for spec in args.apk:
        if "=" not in spec:
            parser.error("--apk must be LABEL=/path/to.apk")
        label, path = spec.split("=", 1)
        if not re.match(r"^[A-Za-z0-9_.-]+$", label):
            parser.error("invalid APK label: %s" % label)
        if label in apks:
            parser.error("duplicate APK label: %s" % label)
        if not Path(path).is_file():
            parser.error("APK not found: %s" % path)
        apks[label] = apk_provenance(path)
        order.append(label)
    if len(order) > 2:
        # More than two is allowed by alternation, but keep a clear error to
        # avoid accidental multi-APK runs in CI.
        parser.error("at most two APKs are supported (e.g. native and conventional)")

    workdir = Path(args.workdir).resolve()
    workdir.mkdir(parents=True, exist_ok=True)
    adb = Adb(args.serial)
    adb.wait_device()
    app_id = args.application_id or DEFAULT_APP_ID
    # Fill application id from metadata if available and not given.
    if args.application_id is None:
        meta = apks[order[0]].get("love-android.json") or {}
        app_id = meta.get("application_id") or DEFAULT_APP_ID

    device = device_provenance(adb)
    config = {
        "runs": args.runs, "warmups": args.warmups,
        "seconds": args.seconds, "warmup": args.warmup,
        "autoquit": args.autoquit, "hold": args.hold,
    }
    meta = {
        "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "script": "tests/android_bench.py",
        "config": config,
        "device": device,
        "application_id": app_id,
        "apks": apks,
        "order": order,
    }
    (workdir / "provenance.json").write_text(json.dumps(meta, indent=2) + "\n")

    install_state = {"apk_sha": None}
    all_runs = []
    # Warmups first, alternating order; then measured runs ABBA.
    plan = []
    labels = list(order)
    for w in range(args.warmups):
        seq = labels if w % 2 == 0 else list(reversed(labels))
        for label in seq:
            plan.append(("warmup", w + 1, label))
    for r in range(args.runs):
        seq = labels if r % 2 == 0 else list(reversed(labels))
        for label in seq:
            plan.append(("measured", r + 1, label))

    for run_type, run_index, label in plan:
        apk_info = apks[label]
        print("== %s run %d: %s (%s)" % (run_type, run_index, label, apk_info["filename"]), flush=True)
        try:
            ensure_installed(adb, app_id, apk_info, install_state)
            mode_writer = write_bench_mode(adb, app_id, config, args.adb_root)
        except AdbError as exc:
            result = {"label": label, "run": run_index, "type": run_type,
                      "apk": apk_info, "error": str(exc)}
            all_runs.append(result)
            continue
        result = run_once(adb, app_id, label, apk_info, config, workdir, run_index, args.adb_root)
        result["type"] = run_type
        result["bench_mode_writer"] = mode_writer
        all_runs.append(result)
        status = "ok" if "error" not in result else "FAIL: " + result["error"]
        print("   %s" % status, flush=True)
        if run_type == "measured":
            (workdir / ("run-%s-%d.json" % (label, run_index))).write_text(
                json.dumps(result, indent=2) + "\n")

    summary = summarize_runs(all_runs)
    for label in summary:
        summary[label]["apk"] = apks[label]
    meta["summary"] = summary
    meta["runs"] = all_runs
    meta["finished_at"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
    (workdir / "benchmark.json").write_text(json.dumps(meta, indent=2) + "\n")
    md = render_markdown(meta, summary)
    (workdir / "benchmark.md").write_text(md + "\n")

    errors = []
    for label, info in summary.items():
        if not info["per_run"]:
            errors.append("%s: no measured runs completed" % label)
        if info["errors"]:
            errors.extend("%s: %s" % (label, e) for e in info["errors"] if e)
    print(md)
    if errors:
        print("\nBENCHMARK FAILURES:", file=sys.stderr)
        for err in errors:
            print("  " + str(err), file=sys.stderr)
        return 1
    print("\nbenchmark complete: %s" % workdir)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
