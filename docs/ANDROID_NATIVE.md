# Native LÖVE on Android (experimental, opt-in)

Status: **implementation in progress on the isolated branch
`feat/love-android-native`.**  This track builds the authentic upstream LÖVE
11.5 Android engine with the LuaNC Native runtime/SDK and an AOT-compiled
game inside a real signed APK.  It is an explicit experimental/opt-in
capability: it does not change the validated desktop checkpoint `eb797c0`
and it is not an independent Quality Lab acceptance.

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
x86_64 `google_apis` emulator (GitHub Actions, KVM) and asserts:

1. cold install/start; `TERMLIB_ANDROID READY` fields (OS Android, identity,
   image 32x32, 4 quad frames, canvas/shader/uniform, 2 fonts, audio/music
   durations > 0); startup `am start -W` time;
2. rendering evidence via host screenshot and the engine's own
   `captureScreenshot` PNG (non-blank by unique-color count);
3. streaming music clock advances; blip plays on touch;
4. single tap + swipe touch events; two simultaneous touches via
   protocol-B evdev `sendevent` (root adb) reach SDL/LÖVE (`max_touches>=2`);
5. D-pad keyboard events;
6. HOME pause → focus lost + process alive → foreground resume → frames
   advance + focus regained;
7. emulator rotation → LÖVE `resize` event and changed window dimensions;
8. QUIT button hit-tested in screen coordinates → FINAL log + clean exit;
9. save file content equals final score; cold restart loads `loaded_score`;
10. Android BACK ends the activity cleanly with no crash signature;
11. resource metrics: APK bytes, startup time, frames/elapsed/frame cost,
    GC KB, PSS, CPU%, touches, score.

Screenshots, logcat, `metrics.json`, audit logs and build logs are CI
artifacts (no APK or emulator image is committed).

## Physical Android device testing package

The ARM64 debug APK is an installable APK for an ARM64 Android 13 device
(Samsung SM-G781U or equivalent); Android 13 is API 33 and the APK's
`minSdk` is 21, `targetSdk` 34.  The workflow uploads the exact APK, its
SHA-256 and `love-android.json`.  The user procedure:

```sh
# Enable USB debugging; connect/authorize the device, then:
adb install -r love_native_android-arm64-v8a-debug.apk
adb shell am start -n org.termlib.love_android_test/org.love2d.android.GameActivity
adb logcat -c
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
- Known limits: see the handoff/README; physical ARM64 runtime and an
  ARM64 emulator run are not claimed; conventional LÖVE comparison CLI
  results and independent Quality Lab acceptance are separate evidence.
