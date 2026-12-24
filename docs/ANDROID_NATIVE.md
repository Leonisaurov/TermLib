# Native LÖVE on Android (experimental, opt-in)

Status: **experimental, opt-in Android track implemented and
emulator-validated in CI on the isolated branch `feat/love-android-native`**.
This track builds the authentic upstream LÖVE 11.5 Android engine with the
LuaNC Native runtime/SDK and an AOT-compiled game inside a real signed APK.
The native x86_64 APK passes the API 34 x86_64 emulator functional/lifecycle
harness (including the focused coroutine/JNI probe), the conventional LÖVE
11.5 (LuaJIT) reference APK passes the same harness, and repeated alternating
benchmark evidence is produced by `benchmark-x86_64`; the ARM64 APK is
built/audited for physical-device testing but no physical-device execution
is claimed without a device log.  It is an explicit experimental/opt-in
capability: it does not change the validated desktop checkpoint `eb797c0`
(integration `79b4cc0`), does not merge to `main`, creates no
tag/publication, preserves historical Q9/Q11/Q12 verdicts and SEC-007/SEC-008
status, and is not an independent Quality Lab acceptance.

## Architecture: upstream love-android, minimal LuaNC adaptation

The product reuses the official `love2d/love-android` 11.5 project
(`7a32a370f9446581678dc2e7fbc4af3aac4643e6`, Gradle 8.1, AGP 8.1.1,
`GameActivity` extending `SDLActivity`, SDL2, OpenAL-soft/Oboe, mpg123,
ogg/vorbis/theora, freetype, PhysFS, OpenGL ES) rather than inventing a new
Android host:

```
APK (app id from manifest)
  classes.dex + resources: upstream GameActivity / SDLActivity Java
  lib/<abi>/
    liblove.so        authentic LÖVE 11.5 engine
                      + LuaNC runtime/SDK (DYNABI 6)
                      + AOT-compiled engine snippets + game modules
                      (no LuaJIT, no PUC-Lua VM, no Lua source, no bytecode)
    libopenal.so, libmpg123.so, libc++_shared.so (upstream)
  assets/             game data only (images, fonts, audio, ...; no *.lua)
```

`GameActivity` is the real upstream entry point: Java loads
`c++_shared`, `mpg123`, `openal`, `love`, then `SDLActivity.nativeRunMain`
dlopens `liblove.so` and calls its `SDL_main` (LÖVE's `src/love.cpp`) on the
SDL native thread.  The JNI platform layer in `src/common/android.cpp`
continues to talk to `GameActivity` (immersive mode, metrics, safe area,
asset enumeration, file paths, audio frequency/burst, vibrate, URL).

LÖVE's bundled LuaJIT is not linked.  `love/src/jni/luanc/Android.mk`
compiles `luanc_rt.c`, `luanc_lib.c`, `luanc_co.c`, `luanc_pattern.c`,
`lnc_api.c`, `lnc_aux.c` and the generated `love_aot.c` as a static `luanc`
library; LÖVE's Android `liblove` module links it instead of `libluajit`.
The shared `0001-luanc-native.patch` provides the desktop/AOT engine
changes (`lnc_aot_setup`, strict loader bridge, `love._aot_game`, compiled
conf/main boot).  The Android-specific patch adds:

- `Android.mk`: link `luanc`, include the SDK headers, define
  `LOVE_LUANC=1`, link `-lm`;
- `src/common/android.cpp`: `checkFusedGame()` recognizes the embedded AOT
  registry identity and mounts the APK's `assets/` through the existing
  AAsset PhysFS archiver (no `game.love`/`main.lua` source is needed);
- `src/love.cpp` (together with the shared patch's `boot.lua` flag): on
  Android the AOT boot function runs directly on the SDL thread's real stack
  (`love._aot_no_coroutine`) instead of LuaNC's separately allocated
  coroutine C stack; ART rejects JNI transitions whose stack pointer is
  outside the calling pthread's bounds with `StackOverflowError`.  The
  shared patch also loads a compiled `conf.lua` from the AOT
  `package.preload` registry when no `conf.lua` file exists in assets.
- `src/common/android_luanc.cpp` + generated `src/common/android_luanc_jni.cpp`
  (built by the `src/common/*.cpp` wildcard) and
  `0003-sdl-android-luanc-jni-proxy.patch` (applied to staged SDL2):
  general coroutine→host-stack JNIEnv bridge.  LuaNC coroutines execute on
  mmap'ed C stacks, while ART only accepts JNI transitions from the calling
  pthread's stack bounds.  SDL's `Android_JNI_SetEnv/GetEnv` wraps and
  returns a per-thread proxy `JNIEnv` whose copied `JNINativeInterface`
  table replaces all JNI entries with generated stubs.  Each stub resolves
  the real function and env, tail-calls directly on the host pthread stack
  (host path), or on a coroutine switches SP to a bridge area inside the
  same pthread stack mapping (below active host frames, above the stack
  guard, checked with `pthread_getattr_np`), copies stack-passed arguments
  (up to 16 slots), preserves varargs/AArch64/x86-64 ABI argument and return
  registers, calls the real JNI function, restores the coroutine stack and
  returns.  Lua C functions themselves stay on the coroutine stack, so
  LuaNC's own C-stack accounting and nested Lua calls (`print`, `luax_convobj`,
  callbacks) work normally.  `coroutine.resume`/`wrap`/`close` wrappers record
  a live host frame anchor on entry (nested coroutine resumes keep the outer
  host anchor/bridge), and worker `LuaThread` states install the same guards.
  No runtime source (`luanc_rt.c`/`luanc_lib.c`/`luanc_co.c`/
  `luanc_pattern.c`), SDK source/ABI, DYNABI 6, runtime signature
  `e15efcb726b4e995` or header identity `ce4f032c1d64eb6c` is changed.
- `0002-love-android-project.patch` keeps `GameActivity` across all common
  configuration changes (`uiMode`, `density`, `locale`, `colorMode`,
  `mcc`/`mnc`, …) so late-boot system configuration updates do not recreate
  the Activity and destroy its SDL native thread.

The same game source also runs under conventional LÖVE 11.5 (the comparison
build) because the fixture uses only the public LÖVE API; the comparison APK
stages it as the upstream embedded `assets/` tree (`assets/main.lua`).

## Build and LuaMake

Manifest additions (optional `android` table in `love.project.lua`, format 1):

```lua
android = {
  application_id = "org.example.game", name = "Example Game",
  version_code = 1, version_name = "1.0",
  min_sdk = 21, target_sdk = 34, compile_sdk = 34,
  orientation = "fullSensor", icon = "icon.png",
  permissions = { "android.permission.INTERNET" },
}
```

Commands:

```sh
luamake love check   --platform android [--abi arm64-v8a|x86_64|all]
luamake love build   --platform android --abi arm64-v8a --mode debug
luamake love package --platform android --abi arm64-v8a
luamake love run     --platform android --abi x86_64 [--serial SERIAL]
```

`check` validates the manifest, target, engine (LÖVE 11.5 with the LuaNC
patch), SDK (DYNABI 6 runtime/tools + Android tools), Android settings and
host toolchain (JDK 17, SDK platform 34, build-tools, NDK, `patch`,
`unzip`, `curl`/`wget`) and reports every diagnostic in one list.  `build`
generates a per-ABI AOT registry (`target=android-<arch>`,
`abi=luanc-dynamic-6`, `runtime=<signature>`), stages the pinned LÖVE source
and upstream love-android tarball (SHA-256 verified), applies the patches to
the staging copy, stages asset-only game assets, runs Gradle/ndk-build and
the native audit, and writes the APK plus `love-android.json` provenance
(versions, ABI, ABI signatures, library hashes, APK hash).  No production
signing key is used; debug and release-validation builds are debug-signed.

Requirements: Linux or macOS host, JDK 17, Android SDK
`platforms;android-34` + `build-tools;34.0.0`, Android NDK
`25.2.9519653`, Gradle wrapper network access on first run.

## Genuine strict AOT audit

`audit_love_android.sh` inspects the APK, not the build tree:

- `apksigner verify`, zip integrity, exactly the requested ABI, correct ELF
  machine, expected upstream native libraries;
- no `libluajit`/Lua interpreter library, no PUC-Lua VM or LuaJIT symbols,
  no `\x1bLua` bytecode signature in any native library;
- no `*.lua`, `*.luac` or `game.love` in the APK; the source marker comment
  from the game is absent from the native libraries;
- `liblove.so` exports `SDL_main` and the LuaNC AOT entry points
  (`lnc_aot_setup`, `lnc_aot_push_game`, `lnc_aot_push_named`), the SDK C
  API and the linked AOT units/functions; its embedded identity carries
  `target=android-<arch> abi=luanc-dynamic-6 runtime=<signature>`.

The emulator test then executes the game and verifies observable behavior
(logs, screenshots, save file), so a startup line alone is never enough.

## Test game

`compiler/interop/examples/love_native_android/` is a compact real LÖVE
game with a required native module (`logic.lua`), a focused coroutine/JNI
probe (`coroutine_probe.lua`), a benchmark workload module
(`android_bench.lua`), `conf.lua`, two generated PNG assets, two WAV assets
(effect + streaming music), images/quads/fonts/canvas/shader, touch
press/move/release and multiple simultaneous touches, keyboard, mouse,
audio/music clock, persistent save file, focus/visible, resize/orientation,
`lowmemory`, clean quit and machine-readable `TERMLIB_ANDROID` markers.

`coroutine_probe.lua` runs in normal mode and logs
`TERMLIB_ANDROID COROUTINE` markers for: create/resume/yield argument
transfer, nested coroutine resume, error propagation and dead-coroutine
re-resume, `coroutine.close` (when provided by the runtime; LuaJIT lacks it
and logs `close=skipped`), `coroutine.wrap` success/error propagation, and a
coroutine lifecycle resumed across three engine frames.  Every coroutine
phase calls JNI-backed LÖVE APIs (`love.window.setTitle`,
`love.window.getSafeArea`, `love.system.hasBackgroundMusic`,
`love.system.vibrate`, `love.system.setClipboardText/getClipboardText`), so
failing the stack bridge aborts the native app with ART
`JNI ... StackOverflowError` instead of passing silently.

`android_bench.lua` activates only when `bench.mode` exists in the app save
directory (written by `tests/android_bench.py` via `run-as`).  It exercises
sprites/batches, canvas+shader, streaming audio, Box2D physics,
filesystem/save, coroutines/callbacks (including JNI-backed calls), an
independent pure-Lua logic loop and cleanup; see
[ANDROID_BENCHMARKS.md](ANDROID_BENCHMARKS.md).

## Emulator automation

`tests/love_android_emulator.sh <apk> <workdir>` runs on a booted API 34
x86_64 `google_apis` emulator (GitHub Actions, 4 cores / 4 GiB RAM, KVM) and
asserts:

1. setup suppresses system ANR/crash dialogs (`hide_error_dialogs`,
   `anr_show_background=0`) and waits 15 s for post-boot services to settle;
   cold install/start; `TERMLIB_ANDROID READY` fields (OS Android, identity,
   image 32x32, 4 quad frames, canvas/shader/uniform, 2 fonts, audio/music
   durations > 0); startup `am start -W` time; app-focus check;
2. rendering evidence via host screenshot and the engine's own
   `captureScreenshot` PNG (non-blank by unique-color count);
3. focused coroutine/JNI probe: basic, nested, error, close (native; explicit
   skipped marker on LuaJIT), wrap, summary `fail=0`, and lifecycle `start` →
   `ok steps=3` across engine frames; probe failure markers fail the run;
4. streaming music clock advances; blip plays on touch;
5. single tap + swipe touch events (calibrating LÖVE density-scaled logical
   coordinates to physical screen pixels using an observed center tap; real
   density 440 dpi = 2.75 scale); two simultaneous touches via protocol-B
   evdev `sendevent` on the primary `virtio_input_multi_touch_1` device
   (root adb), one frame per finger transition on slots 1/2, reaching SDL/
   LÖVE with `max_touches=2` and clean release (`active_touches=0`).  On a
   physical device `--physical`/`--allow-no-root` skips only this root-only
   evdev block and records `multitouch_injected=false`; manual two-finger
   verification is required and stated in the result;
6. D-pad right/left keyboard events (`key=right`, `key=left`);
7. HOME pause → focus lost + process alive → foreground resume → frames
   advance + focus regained;
8. emulator rotation → LÖVE `resize` event and changed window dimensions
   (`392x777` → `801x344` in the recorded run), re-calibrating physical screen
   coordinates from the rotated screenshot;
9. QUIT button hit-tested in screen coordinates → FINAL `reason=quit-button`
   + clean exit;
10. save file content equals final score; cold restart loads `loaded_score`;
11. Android BACK (LÖVE key `escape`) ends the activity cleanly with no crash
    signature;
12. resource metrics: APK/installed bytes, startup/restart time,
    frames/elapsed/frame cost, GC KB, PSS, CPU%, touches, score, plus
    `device_kind` (`emulator`/`physical`) and `multitouch_injected` flags.
    File pulls use `run-as` first with root fallback for physical devices.

The harness also fixes two Lua 5.4/LuaNC vs LuaJIT differences in the test
game: `love.graphics.setScissor` receives integer coordinates (LuaJIT
truncates fractional viewport offsets; LuaNC follows Lua 5.4 integer
checks), and the fixture uses only the public LÖVE API on both engines.

Screenshots, logcat, `metrics.json`, audit logs and build logs are CI
artifacts (no APK or emulator image is committed).

## Latest coroutine/JNI bridge + repeated benchmark validation

<!-- LATEST_EVIDENCE_PLACEHOLDER -->

## Historical Android CI evidence (commit `aa51255`, run `51664101263`)

Workflow `love-android` run
[`51664101263`](https://github.com/Leonisaurov/TermLib/actions/runs/51664101263)
completed with every job green:

- LuaMake Android contract tests (`tests/test_love.lua`): pass.
- Native APK build (`arm64-v8a` + `x86_64`, NDK 25.2.9519653, build-tools
  34.0.0): native APK audits pass for both ABIs.
- Conventional LÖVE 11.5 reference APK (`x86_64`, LuaJIT, embedded assets
  tree): built successfully.
- Native x86_64 API 34 emulator runtime validation: **PASS (all checks)**.
- Conventional x86_64 API 34 emulator reference validation: **PASS (all
  checks)** and metrics comparison produced (`android-compare.md`).
- The repository-wide `matrix` workflow on the same commit
  (`51664101285`) also completed successfully as final regression evidence.

Native audit highlights (from the shipped APKs): debug signature verifies,
zip integrity, exact ABI, correct ELF machine, no LuaJIT/PUC-Lua interpreter
or library symbols, no `\x1bLua` bytecode signature, no `*.lua`/`game.love`
assets, `SDL_main` + `lnc_aot_setup` + `lnc_aot_push_game/named` exported,
17 AOT unit openers linked, embedded identity carrying
`target=android-<arch>`, `abi=luanc-dynamic-6`, `runtime=e15efcb726b4e995`,
and no game source-marker string in the native libraries.

Native functional evidence in the emulator run: assets 32x32 images, 4 sheet
frames, canvas + shader + `time` uniform, 2 fonts, non-zero audio/music
durations, streaming music clock advancing, single tap + swipe, simultaneous
two-finger touch (`max_touches=2`, touches released to 0), D-pad keys
`right`/`left`, HOME pause/resume (frames advanced and focus events
false→true), rotation/resize (`392x777` → `801x344`), QUIT button
(`FINAL reason=quit-button`, score 8), save file
`files/save/termlib_love_android_test/termlib_save.txt = 8`, cold restart
`loaded_score=8`, BACK termination with no crash signature, and non-blank
host/engine screenshots.

Measured Android 14 x86_64 emulator comparison (same game/assets, debug
build, SwiftShader software GLES; single run, noisy):

| Metric | Native AOT (LuaNC) | Conventional (LuaJIT) | Native / conventional |
| --- | --- | --- | --- |
| APK size | 9410545 B | 9136230 B | 0.97x |
| Installed app size | 26036 KiB | 24868 KiB | 0.96x |
| Cold start (`am TotalTime`) | 2352 ms | 2310 ms | 0.98x |
| Warm restart (`am TotalTime`) | 1777 ms | 2373 ms | 1.34x |
| Average frame time | 69.45 ms | 59.899 ms | 0.86x |
| GC heap (`collectgarbage count`) | 1014 KiB | 878 KiB | 0.87x |
| Total PSS | 63130 KiB | 62232 KiB | 0.99x |
| CPU sample (`top`) | 21.8% | 39.2% | n/a (noisy) |
| Simultaneous touches | 2 | 2 | equal |
| Final score | 8 | 8 | equal |

Interpretation: in this single emulator run the native AOT APK is ~3%
larger, starts in essentially the same time, renders within ~14% frame time
of the LuaJIT reference (frame time includes emulator vsync), has ~1% more
PSS, and both runs pass identical functional assertions.  Emulator CPU/PSS
and frame samples vary run-to-run; this is reported as measured evidence,
not a claim of a general performance win.  The native APK contains no Lua
interpreter, LuaJIT, bytecode VM, or Lua source; the Conventional reference
is only a comparison build.

Artifact hashes from this run (debug-signed; keystore is regenerated per CI
run so APK bytes are not reproducible across machines — `love-android.json`
in the artifact is authoritative):

- `x86_64`: `love_native_android-x86_64-debug.apk`, 9410545 bytes,
  SHA-256 `a15b74669c1250cc50b42ef14ab1895b3026fca20c0476c54f95aefd888442ab`,
  `lib/x86_64/liblove.so` SHA-256
  `23d4963389709342fc0f1368014c711c2defa5ecea968865b1e102f2fa4e675c`.
- `arm64-v8a`: `love_native_android-arm64-v8a-debug.apk`, 8980558 bytes,
  SHA-256 `016de48187f047f9f7132fd373f08e62326befb814c26697deff6440c29447f7`,
  `lib/arm64-v8a/liblove.so` SHA-256
  `f7c473cca6921e69d194cb6f27efb90c39b5aa142e7f2e903c20fbcaad634933`.
- AOT registries: x86_64 SHA-256
  `cc745069730fcc01dcb1ae6184ac9e07852aa926a35d015196522ab9b4ca0642`;
  arm64-v8a SHA-256
  `59f36ee855528d6ad46ec3b6b1785649298b4f602d43e35e6bab2fa1bd062e0b`.

## Physical Android device testing package

The ARM64 debug APK (`arm64-v8a`) is an installable debug-signed APK for an
ARM64 Android device (Android 13/API 33 or newer; minSdk 21, targetSdk 34);
conventional ARM64 reference and benchmark builds use the same fixture and
produce `love_native_android-arm64-v8a-conventional-debug.apk`.  The
`love-android-apks` CI artifact contains the exact native APKs, their
SHA-256 and `love-android.json` (authoritative for that build; debug keystore
is regenerated per CI machine, so APK bytes differ across builds even with
identical inputs).  The exact hashes for the latest CI run are recorded in
the latest-evidence section above.

### Automated physical-device run

`tests/love_android_device.sh` is the physical-device handoff script; it
collects `provenance.txt` (APK SHA-256/size, copied `love-android.json`,
device model/ABI/build fingerprint, Android SDK, screen/density), runs the
functional/lifecycle harness in `--physical` mode (root-only evdev
two-finger injection is skipped and recorded as `multitouch_injected=false`;
manual two-finger verification is still required), and then runs the
repeated benchmark unless `--no-benchmark` is passed:

```sh
# USB debugging authorized; debug-signed APKs (run-as works):
tests/love_android_device.sh \
  /path/love_native_android-arm64-v8a-debug.apk /path/device-native \
  --label native --runs 3 --seconds 15

# Conventional reference on the same device:
tests/love_android_device.sh \
  /path/love_native_android-arm64-v8a-conventional-debug.apk \
  /path/device-conventional --label conventional --runs 3 --seconds 15

# Repeated alternating native-vs-conventional benchmark on one device:
python3 tests/android_bench.py \
  --apk native=/path/love_native_android-arm64-v8a-debug.apk \
  --apk conventional=/path/love_native_android-arm64-v8a-conventional-debug.apk \
  --workdir /path/device-bench --runs 3 --warmups 1 --seconds 15
```

The script does not pretend an emulator run is physical: `provenance.txt`
and `metrics.json`/`benchmark.json` record the detected `device_kind`
(`emulator` or `physical`) from device properties.  Attach the complete
`device-*/` directory (functional `metrics.json`, logcat files, screenshots,
`bench/benchmark.json`, `benchmark.md`, `provenance.json`, per-run logcat/
JSON and `love-android.json`) with any physical-device result.

### Manual device procedure

```sh
# Enable USB debugging; connect/authorize the device, then:
adb install -r love_native_android-arm64-v8a-debug.apk
adb logcat -c
adb shell am start -n org.termlib.love_android_test/org.love2d.android.GameActivity
adb logcat -s SDL/APP:* | grep -E 'TERMLIB_ANDROID'
# expected: TERMLIB_ANDROID READY ... image=32x32 ... canvas=true ...
#           TERMLIB_ANDROID COROUTINE summary ... fail=0 close_api=true
#           TERMLIB_ANDROID COROUTINE lifecycle=ok steps=3
#           canvas/shader/audio display, touch circles, QUIT button
```
Touch and drag the screen; the HUD score/keys increase, a green circle
follows each finger (two fingers simultaneously shows two circles); state
explicitly whether two-finger multitouch was checked manually since unrooted
physical devices cannot use the emulator's evdev injection.  Sound and music
play.  Tap **QUIT** (red button top-right of the virtual 640x480 viewport)
and expect `TERMLIB_ANDROID FINAL reason=quit-button` and exit.  Re-launch
and verify `loaded_score` matches the saved score.  Press HOME and return to
verify pause/resume; rotate the device (the manifest uses `fullSensor`) to
verify resize; press BACK to verify clean termination.  Collect logs with
`adb logcat -d -v time > device.logcat.txt` and save data with
`adb shell run-as org.termlib.love_android_test ls -l
files/save/termlib_love_android_test`.  Uninstall with
`adb uninstall org.termlib.love_android_test`.

**Physical-device execution has not been performed by CI or by the agent;
no physical-device result is claimed until a physical-device log/provenance
bucket is attached.**  Emulator validation is explicitly x86_64 API 34
software-GL evidence and is separate from physical ARM64 evidence.

## Provenance, trust boundaries and distribution status

- Engine: LÖVE 11.5 `6eb8d546736d5915a8b5af30b2cf33456dfdcb1a` (zlib).
- Android project: love-android 11.5
  `7a32a370f9446581678dc2e7fbc4af3aac4643e6`, tarball SHA-256
  `d75018e3dda128db41cfa89f9f71786d87f3a8a17c02f0fd6952d0c550a2e687`.
- LuaNC Native: integrated DYNABI 6 (`luanc-dynamic-6`) runtime signature
  `e15efcb726b4e995`, header identity `ce4f032c1d64eb6c`, ABI 1.  The
  coroutine→host-stack bridge adds generated JNIEnv proxy stubs in the
  Android engine/SDL2 patches; it does not edit DYNABI runtime or SDK
  sources and does not change the runtime signature.
- Build: NDK 25.2.9519653 (recorded actual revision), Gradle 8.1, AGP
  8.1.1, compile/target SDK 34, build-tools 34.0.0, minSdk 21.
- The Android track is an **experimental/opt-in** extension of the six
  existing distribution tracks; conventional TermLib/LuaMake artifacts are
  not mixed into it and existing hashes stay unchanged.  `love-android.json`
  records exact pins/version/library hashes/APK SHA-256; APK/debug signing is
  not byte-reproducible across machines because the debug keystore is
  generated locally.
- **No production signing key is used or committed and nothing is
  published.**  Debug-signed APKs are development artifacts; the controlled
  release-signing gate (external secret-store keystore, release-only fail-
  closed build, certificate fingerprint in provenance, debuggable=false,
  physical/release rehearsal and explicit owner authorization) is evaluated
  in [ANDROID_SIGNING.md](ANDROID_SIGNING.md) and has not been executed.
- **Trust boundaries**: upstream Java/SDL2/LÖVE engine runs in the APK; APK
  assets are data processed by LÖVE/PhysFS; the game Lua is compiled AOT
  native code in `liblove.so` (no Lua interpreter/VM/bytecode/source); the
  fixture declares no runtime permissions; Android manifest config-change
  handling keeps the GameActivity/SDL native thread alive.  Debug builds and
  `run-as`/ADB access are validation mechanisms, not a hardened production
  trust model.  See `compiler/interop/love/android/README.md`.
- **Other-front security status preserved**: SEC-007 (High) and SEC-008
  (Medium) are CONFIRMED open in the independent Quality/Security Lab
  assessment of the standalone LuaNC direct-JIT/close candidate (`007d5f4`,
  Q12/Security Lab); this branch does not modify LuaNC runtime sources,
  DYNABI 6 or the runtime signature and does not claim to remediate or close
  SEC-007/SEC-008.  SEC-001/002/003/006 and SEC-005 workflow hardening items
  remain outside this Android portability branch.  Strict LuaNC AOT and
  Native Dynamic remain rejected; this branch is not Quality Lab acceptance.
- Workflow evidence: historical validated checkpoint `aa51255` / run
  `51664101263` (native + conventional emulator + single-run compare) and
  `51664101285` (matrix) are preserved below.  The latest coroutine/JNI +
  repeated benchmark run details, proposed hashes and artifact names are in
  the latest-evidence section above; matrix run results are recorded there
  when complete.  No APK, tag, release, merge to `main`, or publication has
  been performed by this track.
- Known limits / next evidence:
  - Physical ARM64 execution (including manual two-finger multitouch), a
    controlled release-signing rehearsal, and independent Quality Lab
    acceptance are not claimed.  Attach a physical `device-*` result bundle
    from `tests/love_android_device.sh` and physical benchmark logs before
    making physical-device claims.
  - ARM64 emulator execution is not claimed; ARM64 APKs are built/audited
    only.  Emulator validation is API 34 x86_64 SwiftShader/software-GL
    (`-no-audio`) and is labelled `device_kind=emulator`; single-run
    functional metrics are not performance claims.  Repeated methodology,
    workload definitions and raw artifacts are in
    [ANDROID_BENCHMARKS.md](ANDROID_BENCHMARKS.md).
  - The JNIEnv proxy switches only JNI calls made from a coroutine stack to
    a bounded bridge area inside the calling pthread stack (copying up to 16
    stack argument slots and preserving ABI/varargs registers); Lua C
    functions remain on the coroutine stack, so Lua value/heap state and
    LuaNC C-stack accounting are unchanged.  Physical ARM64 stress/long-run
    evidence is still needed to characterize device-specific stack use.
  - Debug-signed APKs only; release signing gate and publication require the
    external-key, owner-authorized process in [ANDROID_SIGNING.md](ANDROID_SIGNING.md).
  - Historical Q9/Q11/Q12 verdicts and SEC-007/SEC-008 status are untouched;
    independent validation remains separate from owner CI green status.
