# Native LÖVE on Android (experimental, opt-in)

Status: **experimental, opt-in Android track implemented and
emulator-validated in CI on the isolated branch `feat/love-android-native`**
(code commit `aa51255`, workflow run `51664101263`).  This track builds the
authentic upstream LÖVE 11.5 Android engine with the LuaNC Native
runtime/SDK and an AOT-compiled game inside a real signed APK.  The native
x86_64 APK passed the full API 34 emulator harness, the conventional LÖVE
11.5 (LuaJIT) reference APK passed the same harness, and a metrics
comparison was produced; the ARM64 APK is built and natively audited but has
not been executed on a physical device.  It is an explicit
experimental/opt-in capability: it does not change the validated desktop
checkpoint `eb797c0` (integration `79b4cc0`), does not merge to `main`,
creates no tag/publication, preserves historical Q9/Q11 verdicts, and is
not an independent Quality Lab acceptance.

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
game with a required native module (`logic.lua`), `conf.lua`, two generated
PNG assets, two WAV assets (effect + streaming music), images/quads/fonts/
canvas/shader, touch press/move/release and multiple simultaneous touches,
keyboard, mouse, audio/music clock, persistent save file, focus/visible,
resize/orientation, `lowmemory`, clean quit and machine-readable
`TERMLIB_ANDROID` markers.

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
3. streaming music clock advances; blip plays on touch;
4. single tap + swipe touch events (calibrating LÖVE density-scaled logical
   coordinates to physical screen pixels using an observed center tap; real
   density 440 dpi = 2.75 scale); two simultaneous touches via protocol-B
   evdev `sendevent` on the primary `virtio_input_multi_touch_1` device
   (root adb), one frame per finger transition on slots 1/2, reaching SDL/
   LÖVE with `max_touches=2` and clean release (`active_touches=0`);
5. D-pad right/left keyboard events (`key=right`, `key=left`);
6. HOME pause → focus lost + process alive → foreground resume → frames
   advance + focus regained;
7. emulator rotation → LÖVE `resize` event and changed window dimensions
   (`392x777` → `801x344` in the recorded run), re-calibrating physical screen
   coordinates from the rotated screenshot;
8. QUIT button hit-tested in screen coordinates → FINAL `reason=quit-button`
   + clean exit;
9. save file content equals final score; cold restart loads `loaded_score`;
10. Android BACK (LÖVE key `escape`) ends the activity cleanly with no crash
    signature;
11. resource metrics: APK/installed bytes, startup/restart time,
    frames/elapsed/frame cost, GC KB, PSS, CPU%, touches, score.

The harness also fixes two Lua 5.4/LuaNC vs LuaJIT differences in the test
game: `love.graphics.setScissor` receives integer coordinates (LuaJIT
truncates fractional viewport offsets; LuaNC follows Lua 5.4 integer
checks), and the fixture uses only the public LÖVE API on both engines.

Screenshots, logcat, `metrics.json`, audit logs and build logs are CI
artifacts (no APK or emulator image is committed).

## Verified CI evidence (commit `aa51255`, run `51664101263`)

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

The ARM64 debug APK is an installable APK for an ARM64 Android 13 device
(Samsung SM-G781U or equivalent); Android 13 is API 33 and the APK's
`minSdk` is 21, `targetSdk` 34.  The workflow uploads the exact APK
(`android-game/build/love/android/arm64-v8a/love_native_android-arm64-v8a-debug.apk`),
its SHA-256 and `love-android.json` in the `love-android-apks` artifact.
For commit `aa51255` / run `51664101263` the ARM64 APK is 8980558 bytes with
SHA-256 `016de48187f047f9f7132fd373f08e62326befb814c26697deff6440c29447f7`
(debug-signed; use the `love-android.json` of the exact artifact you
download).  User procedure:

```sh
# Enable USB debugging; connect/authorize the device, then:
adb install -r love_native_android-arm64-v8a-debug.apk
adb logcat -c
adb shell am start -n org.termlib.love_android_test/org.love2d.android.GameActivity
adb logcat -s SDL/APP:* | grep -E 'TERMLIB_ANDROID'
# expected: TERMLIB_ANDROID READY ... image=32x32 ... canvas=true ...
#           canvas/shader/audio display, touch circles, QUIT button
```
Touch and drag the screen; the HUD score/keys increase, a green circle
follows each finger (two fingers simultaneously shows two circles), sound
and music play.  Tap **QUIT** (red button top-right of the virtual
640x480 viewport) and expect `TERMLIB_ANDROID FINAL reason=quit-button`
and exit.  Re-launch and verify `loaded_score` matches the saved score.
Press HOME and return to verify pause/resume; rotate the device (the test
manifest uses `fullSensor`) to verify resize; press BACK to verify clean
termination.  Collect logs with `adb logcat -d -v time > device.logcat.txt`
and save data with `adb shell run-as org.termlib.love_android_test ls -l
files/save/termlib_love_android_test`.  Uninstall with
`adb uninstall org.termlib.love_android_test`.

**Physical-device execution has not yet been performed by CI or by the
agent; no physical-device result is claimed until a run log is provided.**

## Provenance and distribution

- Engine: LÖVE 11.5 `6eb8d546736d5915a8b5af30b2cf33456dfdcb1a` (zlib).
- Android project: love-android 11.5
  `7a32a370f9446581678dc2e7fbc4af3aac4643e6`, tarball SHA-256
  `d75018e3dda128db41cfa89f9f71786d87f3a8a17c02f0fd6952d0c550a2e687`.
- LuaNC Native: integrated DYNABI 6 (`luanc-dynamic-6`) runtime signature
  `e15efcb726b4e995`, ABI 1.
- Build: NDK 25.2.9519653 (recorded actual revision), Gradle 8.1, AGP
  8.1.1, compile/target SDK 34, build-tools 34.0.0, minSdk 21.
- The Android track is an **experimental/opt-in** extension of the six
  existing distribution tracks; conventional TermLib/LuaMake artifacts are
  not mixed into it and existing hashes stay unchanged.  APK/debug signing
  is not byte-reproducible across machines because the debug keystore is
  generated locally; metadata records the exact inputs and hashes, and the
  build is deterministic up to signing.  A release policy with a controlled
  keystore is required before publication.
- Verified evidence reference: code commit `aa51255`, workflow
  `love-android` run `51664101263` (native + conventional emulator + compare),
  repository `matrix` run `51664101285` (success).  This documented status
  commit changes documentation only and does not alter code, APK inputs, or
  the validated desktop checkpoint (`integration/g10-luanc` `79b4cc0`,
  product `eb797c0`).
- Known limits / next concrete steps:
  - Physical ARM64 device execution and independent Quality Lab acceptance
    are not claimed; the physical-device procedure and exact ARM64 artifact
    above are the handoff.  A physical device run log (logcat, screenshots,
    save file, `dumpsys meminfo`) is the next evidence to attach.
  - An ARM64 emulator run is not claimed (emulator validation is API 34
    x86_64); ARM64 is built/audited only.
  - LÖVE's Android boot runs on the SDL pthread stack so JNI calls are inside
    the thread bounds.  Game-created Lua coroutines that call JNI-backed
    LÖVE APIs from LuaNC's separately allocated coroutine C stack have not
    been covered by this fixture; a coroutine probe is the next test to add
    before claiming full coroutine-plus-engine API compatibility.
  - The conventional LÖVE comparison is emulator-only, single-run, noisy
    (SwiftShader software GLES, `-no-audio`) and not a performance claim.
  - Debug-signed APKs only; a controlled release keystore policy is required
    before publication.  No APK, release tag or publication was created by
    this track; independent validation and Q9/Q11 historical verdicts remain
    separate.
