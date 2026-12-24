# Android benchmark methodology (native AOT LÖVE vs conventional LÖVE)

Status: **experimental benchmark harness for the opt-in Android track**
(`feat/love-android-native`).  It replaces a single emulator run with a
repeatable, alternating warmup/measured protocol and separates emulator from
physical-device evidence.  It does not alter the validated desktop checkpoint
(`integration/g10-luanc` `79b4cc0`, product `eb797c0`), does not change
DYNABI 6 or its runtime signature `e15efcb726b4e995`, and does not claim
independent Quality Lab acceptance.

## What is compared

The same `compiler/interop/examples/love_native_android` project is built
twice:

- **native**: authentic LÖVE 11.5 Android engine + LuaNC AOT-executed game
  and engine snippets (`liblove.so` contains no interpreter, LuaJIT, bytecode
  VM or Lua source); and
- **conventional**: the unmodified upstream LÖVE 11.5 Android engine
  (LuaJIT), same game source staged as the embedded `assets/` tree.

Both are debug-signed, debug builds for the same ABI and run on the same
device in the same session.  The benchmark isolates the fixture into
`bench.mode` activation so the normal functional fixture does not pay for
benchmark-only resources.

## Workloads exercised in bench mode

`compiler/interop/examples/love_native_android/android_bench.lua` implements
the measured frame loop:

- **sprites/batches**: 192 sprites in one `SpriteBatch`, positions updated
  every frame and drawn through an offscreen canvas;
- **canvas/shader**: 640x480 canvas rendered with a GLSL shader uniform;
- **audio/streaming**: looping streaming `assets/music.wav`, clock read every
  frame, periodic `assets/blip.wav` effect;
- **physics**: Box2D world with a static ground edge and 32 dynamic bodies
  stepped every frame (`world:step(1/60, 8, 3)`), drawn as rectangles;
- **filesystem/save**: every fifth frame writes and reads back a 520-byte save
  record, checks equality and reports bytes/reads/writes/time;
- **coroutines/callbacks**: a 12-coroutine persistent pool resumed every
  frame; one coroutine calls JNI-backed LÖVE APIs (`love.window.setTitle`,
  `love.window.getSafeArea`) across yields and thus also exercises the
  host-stack C-call bridge;
- **independent Lua logic**: a pure-Lua deterministic arithmetic loop
  (`50,000` iterations per frame) timed around the call, reported as
  `lua_logic_ops_s` independent of rendering/audio/vsync;
- **cleanup**: music stopped, source/batch/canvas/shader/physics/coroutine
  references released, `collectgarbage("collect")` run and timed/reported as
  `cleanup_ms` and `cleanup_gc_kb`.

`coroutine_probe.lua` separately covers coroutine creation/resume/yield,
nested coroutines, error propagation, `coroutine.close` when available,
`coroutine.wrap`, JNI-backed API calls from every phase, and a coroutine
resumed once per engine frame (lifecycle).  It runs in normal functional
mode and is asserted by `tests/love_android_emulator.sh`.

## Measurement protocol

`tests/android_bench.py` orchestrates the runs over ADB:

1. records device properties (`ro.product.*`, build fingerprint, ABI, Android
   release/SDK, `ro.kernel.qemu`/hardware to classify `emulator` or
   `physical`, display size/density) and APK path/size/SHA-256 plus adjacent
   `love-android.json`;
2. installs the exact APK bytes, clears app data for each run, writes
   `bench.mode` into the app's internal save directory through `run-as`
   (debug build) or rooted emulator fallback, and clears the logcat;
3. measures **cold startup** with `am start -W` (`TotalTime`/`ThisTime`);
4. runs one discarded **warmup** pass per APK, then `N` measured runs in
   alternating order (ABBA when comparing two APKs) so drift affects both;
5. waits for `TERMLIB_ANDROID BENCH DONE`, records the app's own measurement
   line plus external `dumpsys meminfo`, `top` CPU sample and `/proc/<pid>/stat`;
6. measures a **warm HOME→launch resume** time after `KEYCODE_HOME` and a
   second `am start -W` (PID before/after recorded; this is a resume of the
   existing process when Android keeps it, not a cold start);
7. stops the app, writes per-run JSON/logcat and aggregates median/min/max in
   `benchmark.json` / `benchmark.md`.

Definitions of reported metrics:

| Metric | Source / definition |
| --- | --- |
| APK / installed size | host byte count + SHA-256; `pm path` + `du -sk` on device |
| Cold startup | `am start -W` `TotalTime` after fresh `pm clear`/install |
| Warm resume | second `am start -W` after HOME (same or new PID recorded) |
| Frame times | wall-clock `love.timer.getTime()` between `love.update` calls in the measured window; median/p95/p99/max from sorted samples (includes engine draw/present/vsync) |
| CPU total / CPU per frame | `/proc/self/stat` `utime+stime` delta around the measured window (Android Linux `USER_HZ=100` -> 10 ms/tick), divided by measured frames |
| Equivalent CPU-only FPS | `1000 / cpu_ms_per_frame` (CPU-bound theoretical frame rate on one core, independent of GPU/vsync) |
| FPS | measured frames / measured-wall seconds |
| Independent Lua logic | pure-Lua operations / elapsed pure-Lua time (`lua_logic_ops_s`) |
| GC / allocation | `collectgarbage("count")` at window start, peak, end and after cleanup; app-reported `pss_kb`/`rss_kb` from `/proc/self/smaps_rollup` (fallback `/proc/self/status`), external `dumpsys meminfo` PSS/RSS |
| Workload counters | physics steps, save writes/reads/bytes/ms, coroutine yields/done, music clock, cleanup ms |
| Long-run stability | longer `--seconds` run emits per-second `BENCH SAMPLE` lines with frames/frame percentiles/GC/RSS/PSS/logic/audio/physics/save/coroutine counters; per-run logcat is retained |
| Thermal | `/sys/class/thermal/thermal_zone*/temp` and type snapped before/after the run when readable; `null`/absent on emulators without thermal zones |

The script fails a run if the workload marker/checks fail, frames=0,
physics/save/coroutine/logic/audio did not advance, or `cpu_ms` is missing.
It does not turn differences into a performance win claim.

## Running

Emulator (CI does this in `benchmark-x86_64`; requires a booted AVD/emulator
with root adb for the fallback path):

```sh
python3 tests/android_bench.py \
  --apk native=/path/to/love_native_android-x86_64-debug.apk \
  --apk conventional=/path/to/love_native_android-x86_64-conventional-debug.apk \
  --workdir /tmp/android-bench-work \
  --application-id org.termlib.love_android_test \
  --runs 3 --warmups 1 --seconds 12 --adb-root
```

Physical device (ARM64 debug APKs; `run-as` needs the debug-signed build):

```sh
python3 tests/android_bench.py \
  --apk native=/path/to/love_native_android-arm64-v8a-debug.apk \
  --apk conventional=/path/to/love_native_android-arm64-v8a-conventional-debug.apk \
  --workdir ~/android-bench-arm64 \
  --application-id org.termlib.love_android_test \
  --runs 3 --warmups 1 --seconds 15
```

Longer soak/stability example: add `--seconds 180 --runs 1 --warmups 0`
(or run the same APK once with `--runs 1` and inspect per-second
`BENCH SAMPLE` lines and external memory samples).  A physical run is only
physical-device evidence when `provenance.json`/`benchmark.md` record
`device_kind=physical` and the logcat/provenance are attached; an emulator
run is always labelled **emulator** and is never presented as a physical
measurement.

Result files in `--workdir`:

- `provenance.json` / `provenance.txt` — device, APK hashes, config, order;
- `benchmark.json` — every run, raw markers, external meminfo/top, summary;
- `benchmark.md` — human-readable median table (emulator/physical labelled);
- `run-<label>-<run>.json`, `logcat-<label>-<run>.txt` — per-run evidence.

## CI evidence

The `love-android` workflow builds both APKs, runs the functional/lifecycle
emulator harness for each, and runs `benchmark-x86_64` with one warmup and
three measured alternating runs each, uploading `love-android-benchmark`
(`benchmark.json`, `benchmark.md`, provenance, logcats).  Emulator results in
CI are software-GL (`-gpu swiftshader_indirect`, `-no-audio`) and are labelled
as emulator evidence; physical ARM64 runs must be attached separately.
