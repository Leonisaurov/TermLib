#!/usr/bin/env python3
"""Inject a real two-finger touch gesture into an Android emulator/device.

Finds the multi-touch input device with `getevent -pl`, maps two screen
coordinates to the device's ABS_MT_POSITION ranges and emits a protocol-B
multi-touch down/move/up sequence with `sendevent` (requires root adb, as on
a debuggable AOSP/google_apis emulator image).  This reaches the Android
InputReader and SDL's Android touch path like a real touchscreen, unlike
`input tap` which is single-pointer.

usage: android_multitouch.py [--serial SERIAL] [--width W --height H]
"""
import argparse
import re
import subprocess
import sys
import time


def adb_cmd(serial):
    cmd = ["adb"]
    if serial:
        cmd += ["-s", serial]
    return cmd


def run(serial, args, check=True, timeout=60):
    proc = subprocess.run(adb_cmd(serial) + args, capture_output=True, text=True, timeout=timeout)
    if check and proc.returncode != 0:
        raise RuntimeError("adb %s failed (%d): %s %s" % (
            " ".join(args), proc.returncode, proc.stdout, proc.stderr))
    return proc


def screen_size(serial):
    out = run(serial, ["shell", "wm", "size"]).stdout
    over = re.search(r"Override size:\s*(\d+)x(\d+)", out)
    phys = re.search(r"Physical size:\s*(\d+)x(\d+)", out)
    match = over or phys
    if not match:
        raise RuntimeError("cannot parse wm size output: %r" % out)
    return int(match.group(1)), int(match.group(2))


def parse_devices(text):
    devices = []
    cur = None
    for line in text.splitlines():
        m = re.match(r"add device \d+:\s+(/dev/input/event\d+)", line)
        if m:
            cur = {"path": m.group(1), "name": "", "x": None, "y": None, "slot": False}
            devices.append(cur)
            continue
        if cur is None:
            continue
        m = re.search(r'name:\s+"?([^"]*)"?', line)
        if m and not cur["name"]:
            cur["name"] = m.group(1).strip()
        m = re.search(r"ABS_MT_POSITION_X\s*:\s*value\s+-?\d+,\s*min\s+(-?\d+),\s*max\s+(-?\d+)", line)
        if m:
            cur["x"] = (int(m.group(1)), int(m.group(2)))
        m = re.search(r"ABS_MT_POSITION_Y\s*:\s*value\s+-?\d+,\s*min\s+(-?\d+),\s*max\s+(-?\d+)", line)
        if m:
            cur["y"] = (int(m.group(1)), int(m.group(2)))
        if "ABS_MT_SLOT" in line:
            cur["slot"] = True
    return [d for d in devices if d["x"] and d["y"] and d["slot"]]


def map_axis(value, lo, hi, size):
    if size <= 1:
        return lo
    value = max(0, min(size - 1, value))
    return int(round(lo + (hi - lo) * value / float(size - 1)))


def send_events(serial, device, lines):
    # Fail loudly if any sendevent invocation is rejected.
    payload = "set -e\n" + "\n".join(lines)
    proc = run(serial, ["shell", "sh", "-c", payload], check=False)
    if proc.returncode != 0:
        raise RuntimeError("sendevent failed: %s %s" % (proc.stdout, proc.stderr))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--serial", default="")
    ap.add_argument("--width", type=int, default=0)
    ap.add_argument("--height", type=int, default=0)
    args = ap.parse_args()
    serial = args.serial

    # Root adbd is needed to write /dev/input/event* on a userdebug emulator.
    run(serial, ["root"], check=False)
    run(serial, ["wait-for-device"], check=True)
    run(serial, ["shell", "setenforce", "0"], check=False)
    run(serial, ["shell", "settings", "put", "system", "show_touches", "0"], check=False)

    width, height = args.width, args.height
    if width <= 0 or height <= 0:
        width, height = screen_size(serial)

    proc = run(serial, ["shell", "getevent", "-pl"], check=False)
    devices = parse_devices(proc.stdout)
    if not devices:
        raise RuntimeError("no multi-touch input device found (getevent -pl):\n%s" % proc.stdout[:2000])
    def score(d):
        name = d["name"].lower()
        m = re.search(r"multi_touch(?:_(\d+))?$", name)
        if m:
            suffix = int(m.group(1) or "1")
            # The emulator registers one multi-touch input device per virtual
            # display; the primary display touchscreen is *_multi_touch_1.
            dev_score = 200 - suffix
        elif "touchscreen" in name:
            dev_score = 50
        elif "touch" in name:
            dev_score = 20
        else:
            dev_score = 0
        return (dev_score, (d["x"][1] - d["x"][0]) + (d["y"][1] - d["y"][0]))
    devices.sort(key=score, reverse=True)
    dev = devices[0]
    print("multitouch: device %s (%s) X=%s Y=%s screen=%dx%d" % (
        dev["path"], dev["name"], dev["x"], dev["y"], width, height), flush=True)

    # Two points well inside the screen, away from the QUIT button in the top
    # right of the virtual viewport.
    p1 = (int(width * 0.32), int(height * 0.52))
    p2 = (int(width * 0.68), int(height * 0.52))
    p1m = (p1[0], int(height * 0.60))
    p2m = (p2[0], int(height * 0.60))

    def raw(pt):
        return map_axis(pt[0], dev["x"][0], dev["x"][1], width), \
               map_axis(pt[1], dev["y"][0], dev["y"][1], height)

    x1, y1 = raw(p1)
    x2, y2 = raw(p2)
    x1m, y1m = raw(p1m)
    x2m, y2m = raw(p2m)
    d = dev["path"]
    EV_SYN, EV_KEY, EV_ABS = 0, 1, 3
    SYN_REPORT = 0
    BTN_TOUCH = 330
    ABS_MT_SLOT = 47
    ABS_MT_POSITION_X = 53
    ABS_MT_POSITION_Y = 54
    ABS_MT_TRACKING_ID = 57
    ABS_MT_PRESSURE = 58

    def ev(t, c, v):
        return "sendevent %s %d %d %d" % (d, t, c, v)

    # One SYN_REPORT frame per pointer transition: the emulator's virtio
    # InputReader handles single-slot frames deterministically, so both
    # fingers are seen for down, movement and release.  Slots 1 and 2 are
    # used (not slot 0) because slot-0 ABS_MT_SLOT updates injected through
    # evdev are ignored by the Android 14 goldfish/ranchu InputReader.
    down0 = [
        ev(EV_ABS, ABS_MT_SLOT, 1), ev(EV_ABS, ABS_MT_TRACKING_ID, 1001),
        ev(EV_ABS, ABS_MT_POSITION_X, x1), ev(EV_ABS, ABS_MT_POSITION_Y, y1),
        ev(EV_ABS, ABS_MT_PRESSURE, 120),
        ev(EV_KEY, BTN_TOUCH, 1), ev(EV_SYN, SYN_REPORT, 0),
    ]
    down1 = [
        ev(EV_ABS, ABS_MT_SLOT, 2), ev(EV_ABS, ABS_MT_TRACKING_ID, 1002),
        ev(EV_ABS, ABS_MT_POSITION_X, x2), ev(EV_ABS, ABS_MT_POSITION_Y, y2),
        ev(EV_ABS, ABS_MT_PRESSURE, 120), ev(EV_SYN, SYN_REPORT, 0),
    ]
    move0 = [
        ev(EV_ABS, ABS_MT_SLOT, 1), ev(EV_ABS, ABS_MT_POSITION_Y, y1m),
        ev(EV_SYN, SYN_REPORT, 0),
    ]
    move1 = [
        ev(EV_ABS, ABS_MT_SLOT, 2), ev(EV_ABS, ABS_MT_POSITION_Y, y2m),
        ev(EV_SYN, SYN_REPORT, 0),
    ]
    back0 = [
        ev(EV_ABS, ABS_MT_SLOT, 1), ev(EV_ABS, ABS_MT_POSITION_Y, y1),
        ev(EV_SYN, SYN_REPORT, 0),
    ]
    back1 = [
        ev(EV_ABS, ABS_MT_SLOT, 2), ev(EV_ABS, ABS_MT_POSITION_Y, y2),
        ev(EV_SYN, SYN_REPORT, 0),
    ]
    up0 = [
        ev(EV_ABS, ABS_MT_SLOT, 1), ev(EV_ABS, ABS_MT_TRACKING_ID, -1),
        ev(EV_SYN, SYN_REPORT, 0),
    ]
    up1 = [
        ev(EV_ABS, ABS_MT_SLOT, 2), ev(EV_ABS, ABS_MT_TRACKING_ID, -1),
        ev(EV_KEY, BTN_TOUCH, 0), ev(EV_SYN, SYN_REPORT, 0),
    ]
    send_events(serial, d, down0)
    time.sleep(0.25)
    send_events(serial, d, down1)
    time.sleep(0.5)
    send_events(serial, d, move0)
    time.sleep(0.2)
    send_events(serial, d, move1)
    time.sleep(0.35)
    send_events(serial, d, back0)
    time.sleep(0.2)
    send_events(serial, d, back1)
    time.sleep(0.35)
    send_events(serial, d, up0)
    time.sleep(0.2)
    send_events(serial, d, up1)
    print("multitouch: two-finger down/move/up sent", flush=True)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # noqa: BLE001
        print("multitouch: %s" % exc, file=sys.stderr)
        sys.exit(1)
