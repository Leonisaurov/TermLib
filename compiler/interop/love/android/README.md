# Native LÖVE on Android (experimental, opt-in)

This directory adapts the authentic upstream **love-android 11.5** project
(Gradle + `GameActivity`/SDLActivity + SDL2 + OpenAL-soft/Oboe + mpg123 +
ogg/vorbis/theora + freetype + PhysFS + OpenGL ES) to the LuaNC Native SDK.

It is the Android counterpart of `compiler/interop/love/`: the same pinned
LÖVE 11.5 engine, the same LuaNC AOT registry and the strict no-interpreter
contract, packaged as a real signed APK that runs on Android 5.0+ (API 21+).

## What is reused and what changes

Pinned upstream inputs (fetched at build time, never vendored here):

| Component | Pinned revision | SHA-256 / commit |
| --- | --- | --- |
| `love2d/love` (engine) | release 11.5 `6eb8d546736d5915a8b5af30b2cf33456dfdcb1a` | engine checkout supplied to LuaMake |
| `love2d/love-android` | tag 11.5 `7a32a370f9446581678dc2e7fbc4af3aac4643e6` | tarball `d75018e3dda128db41cfa89f9f71786d87f3a8a17c02f0fd6952d0c550a2e687` |

Patches (in `patches/`, applied only to the Android staging copy):

1. `0001-love-android-luanc.patch` (LÖVE source, on top of the shared
   `love/patches/0001-luanc-native.patch`):
   - `Android.mk`: link the LuaNC static `luanc` target instead of
     `libluajit`, add the LuaNC SDK include directory and `-DLOVE_LUANC=1`,
     link `-lm`;
   - `src/common/android.cpp`: `checkFusedGame()` recognizes the AOT build
     (its embedded registry identity) and mounts APK `assets/` through the
     upstream AAsset PhysFS archiver — no `game.love`/`main.lua` source is
     needed;
   - `src/love.cpp` (with the shared patch's `boot.lua` flag): on Android the
     AOT boot function runs directly on the SDL thread's real stack
     (`love._aot_no_coroutine`) instead of LuaNC's separate coroutine C
     stack, so JNI calls from LÖVE engine callbacks stay inside the pthread
     bounds ART requires (a foreign stack makes ART raise
     `StackOverflowError`);
   - `src/common/android_luanc.cpp` + generated
     `src/common/android_luanc_jni.cpp` (both automatically compiled by the
     `src/common/*.cpp` wildcard): general LuaNC coroutine→host-stack JNI
     bridge.  LuaNC runs game coroutines on mmap'ed stacks; ART rejects JNI
     transitions whose SP is outside the calling pthread's bounds.  Instead
     of moving Lua C functions (which could disturb LuaNC's C-stack
     accounting for nested `lua_call`/`lua_pcall`), the engine installs a
     per-thread proxy `JNIEnv` (wrapped in `Android_JNI_SetEnv/GetEnv` by
     `0003-sdl-android-luanc-jni-proxy.patch`) whose function table has one
     generated stub per `JNINativeInterface` entry.  Each stub calls the
     real JNI function directly on the host pthread stack, or on a bridge
     area inside the calling pthread's own stack mapping when invoked from a
     coroutine stack (copying stack-passed args and preserving varargs/ABI
     registers), then restores the coroutine stack.  `coroutine.resume`/
     `wrap`/`close` are wrapped with host-anchor guards so nested coroutine
     activity keeps a live host frame as the bridge base; no runtime source,
     SDK ABI, DYNABI 6 identity or runtime signature `e15efcb726b4e995` is
     changed.  `LuaThread.cpp` installs the same guard on worker Lua states.
2. `0002-love-android-project.patch` (love-android Gradle/NDK project):
   configurable ABI, min/target/compile SDK, build-tools, NDK path/version
   and ndk-build job count; API 21 / arm64-v8a + x86_64 defaults; the
   `GameActivity` manifest accepts all common configuration changes
   (`uiMode`, `density`, `fontScale`, `locale`, `colorMode`, `mcc`/`mnc`, …)
   so late-boot system configuration updates do not relaunch/recreate the
   game Activity and lose its native thread.

3. `0003-sdl-android-luanc-jni-proxy.patch` (SDL2 source, applied to the
   staged `love/src/jni/SDL2` tree by the builder): `SDL_android.c`
   `Android_JNI_SetEnv/GetEnv` wraps/stores the per-thread proxy JNIEnv from
   `lnc_android_jni_proxy_wrap` so SDL, LÖVE and PhysFS JNI calls made from
   Lua coroutines traverse the host-stack JNI bridge.

The app flavor is upstream `embedNoRecord`: `GameActivity` is the authentic
LÖVE Android entry point (`getLibraries` = `c++_shared`, `mpg123`, `openal`,
`love`), while the AOT-native game's assets are copied into
`app/src/embed/assets/` (asset files only, never Lua source).  The game's
`main.lua`, `conf.lua`, required modules and the 14 embedded LÖVE engine
snippets are compiled by `tools/love_aot.lua` into the **same liblove.so**
that contains the authentic engine; there is no Lua interpreter, LuaJIT,
bytecode VM or Lua source in the APK.

## LuaMake lifecycle

The manifest (`love.project.lua`) gains an optional `android` table; nothing
changes for desktop projects:

```lua
return {
  format = "luanc-love-project", version = 1, name = "my-game",
  entry = "main.lua", modules = { "main.lua", "conf.lua" },
  assets = { "assets/logo.png" },
  engine = { love = "11.5", snippets = "auto" },
  runtime = { mode = "strict" },
  target = { os = "android" },
  optimize = 1,
  android = {
    application_id = "org.example.mygame",
    name = "My Game",
    version_code = 1, version_name = "1.0",
    min_sdk = 21, target_sdk = 34, compile_sdk = 34,
    orientation = "fullSensor",          -- or landscape / portrait / ...
    icon = "icon.png",                   -- optional PNG
    permissions = { "android.permission.INTERNET" },
  },
}
```

Commands (from a project whose `xmake.lua` has `set_framework("love")` and
`love_project{ engine = "...", build_dir = "..." }`):

```sh
luamake love check   --platform android [--abi arm64-v8a|x86_64|all]
luamake love build   --platform android --abi arm64-v8a --mode debug
luamake love package --platform android --abi arm64-v8a
luamake love run     --platform android --abi x86_64 [--serial SERIAL]
```

`check` validates the manifest, engine (LÖVE 11.5 with the LuaNC patch),
SDK (DYNABI 6 runtime/SDK + Android tools), target, Android config and host
toolchain (Android SDK, NDK, JDK 17, patch/unzip/curl) with one diagnostic
list.  `build` generates an ABI-specific AOT registry (identity
`target=android-<arch> abi=luanc-dynamic-6 runtime=<signature>`), stages the
engine/upstream project, compiles liblove.so with NDK and Gradle, signs the
APK with the debug key and runs the native APK audit before returning.

Toolchain requirements (also checked by `love check --platform android`):

- Linux/macOS host with **JDK 17** (`JAVA_HOME` or `java` on PATH),
  `patch`, `unzip`, `curl`/`wget`, `sha256sum`/`shasum`.
- Android SDK with `platforms;android-34` and a build-tools version
  (default 34.0.0), `ANDROID_SDK_ROOT`/`ANDROID_HOME`.
- Android NDK 25.2.9519653 (`ANDROID_NDK_HOME`/`ANDROID_NDK_ROOT` or
  `$ANDROID_SDK/ndk/25.2.9519653`).  The build records the actual revision.
- Network for the first Gradle wrapper/AGP/AndroidX download (Gradle 8.1).

No production signing credentials are used; both debug and the debug-signed
release validation build use a debug keystore.

## Builder and audit

`love_android_build.sh <love-src> <build-dir> <registry.c> <sdk> <abi>` is
the low-level tool called by LuaMake.  Its output is:

- `build/love/android/<abi>/<project>-<abi>-<mode>.apk`
- `build/love/android/<abi>/love-android.json` — provenance: ABI, target
  arch, app id/name/version, min/target/compile SDK, build-tools, NDK and
  Gradle versions, LÖVE commit/version, love-android commit, AOT identity
  (runtime ABI + signature), APK SHA-256, every packaged native library
  path/size/SHA-256, permissions, signing mode, audit status;
- `build/love/android/<abi>/audit.log`, `build.log`, `gradle.log`,
  `love_aot.c`/`love_aot.meta`.

`audit_love_android.sh` inspects the APK itself (no build-tree assumption):

- APK signature verifies; zip integrity; exactly the requested ABI;
  `liblove.so` ELF machine matches the ABI; expected upstream libraries
  (`libopenal.so`, `libmpg123.so`, `libc++_shared.so`) present;
- no `libluajit`/Lua interpreter library, no Lua VM/LuaJIT symbols, no
  `\x1bLua` bytecode signature, no `*.lua`/`*.luac`/`game.love` assets;
- `liblove.so` exports `SDL_main` and the LuaNC AOT entry points
  (`lnc_aot_setup`, `lnc_aot_push_game`, `lnc_aot_push_named`) and the SDK
  C API; AOT units/functions are linked; the identity string contains
  `target=android-<arch>`, `abi=luanc-dynamic-6` and a runtime signature;
- the game's source marker comment does not appear in any native library.

The emulator/device harness is `tests/love_android_emulator.sh`; it drives
the installed APK through cold start, rendering/screenshots, single touch,
swipe, simultaneous two-finger evdev injection (`tests/android_multitouch.py`),
keyboard, streaming music evolution, HOME pause/resume, rotation/resize,
QUIT clean exit, persistent save across restart, Android BACK termination
and emits `metrics.json`.  It also asserts the focused
`coroutine_probe.lua` module (create/resume/yield/error/close/nesting/
`wrap`/JNI-backed APIs/lifecycle across frames).  On physical devices pass
`--physical` (implies `--allow-no-root`): root-only evdev multi-touch is
skipped and recorded; `run-as` reads app files/save data.

Repeated benchmark harness: `tests/android_bench.py` installs each APK,
writes `bench.mode` via `run-as`, discards warmups, alternates measured runs
and records frame median/p95/p99, CPU/frame and equivalent CPU FPS, pure Lua
logic throughput, PSS/RSS/GC, audio/physics/save/coroutines, cleanup, cold
and warm startup, thermal samples where available, and emulator/physical
provenance.  The fixture's `android_bench.lua` executes sprites/batches,
canvas+shader, streaming audio, Box2D physics, save I/O, coroutines/callbacks
and cleanup.  See `docs/ANDROID_BENCHMARKS.md`.  Physical-device workflow:
`tests/love_android_device.sh <apk> <workdir>` runs provenance, the
functional harness in `--physical` mode and the repeated benchmark.

## Security boundaries and signing status (Android track)

- The APK is built from pinned upstream LÖVE 11.5 (`6eb8d546…`) and
  love-android 11.5 (`7a32a370…` tarball SHA-256 `d75018e3…`) plus the
  patches in this directory; `love-android.json` records exact engine/NDK/
  Gradle versions, ABI, runtime/header identities and hashes of the packaged
  APK/native libraries.  Audit verifies signature, zip integrity, exact ABI,
  no Lua interpreter/VM/bytecode/source and the game source marker.
- All current CI APKs are **debug-signed** with a per-build debug keystore;
  APK bytes are not reproducible across machines/CI runs.  No production
  signing key is stored or used.  Before any publication a controlled release
  signing policy is required: release build, keystore supplied from an
  external secret store (never committed), `apksigner verify --print-certs`
  and certificate fingerprint recorded in provenance, debuggable must be
  false, and `love-android.json`/audit updated to identify the release mode.
  This track does not publish APKs, tags, releases or merge to `main`.
- Trust model: upstream Java `GameActivity`/`SDLActivity` and SDL2 run the
  native engine; APK assets are untrusted data (images/audio) processed by
  LÖVE/PhysFS; the game Lua is AOT-compiled native code in `liblove.so`.
  Android manifest accepts common configuration changes to keep the
  GameActivity/SDL thread alive (documented above).  No network/storage
  permissions are requested by the fixture manifest.  Debug builds are not
  a hardened production target; `run-as`/ADB access is part of the validation
  workflow only.
- Historical/other-front findings: **SEC-007 (High)** and **SEC-008
  (Medium)** are CONFIRMED open for the standalone LuaNC direct-JIT/close
  candidate evaluated by Quality/Security Lab (`007d5f4` / Q12); this
  Android branch does not change LuaNC runtime sources or DYNABI 6
  (`e15efcb726b4e995`) and does not claim to remediate them.  SEC-001/002/
  003/006 hardening items likewise remain outside this track.  Strict LuaNC
  AOT and Native Dynamic remain rejected; this Android APK is an
  experimental/opt-in portability artifact, not independent acceptance.

## Platform support and limits (this tree)

- Supported ABIs: `arm64-v8a` and `x86_64`.
- Minimum SDK 21 (Android 5.0); default target/compile SDK 34 (Android 14).
- Linux x86-64 emulator validation is automated in CI (x86_64 APK); the
  arm64-v8a APK is built and audited, and is the physical Android 13+
  device artifact.  No physical-device run is claimed by the build.
- Experimental/opt-in track: do not treat an APK build or emulator run as
  independent Quality Lab acceptance.
