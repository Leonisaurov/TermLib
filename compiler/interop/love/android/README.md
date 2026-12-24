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
     `StackOverflowError`).
2. `0002-love-android-project.patch` (love-android Gradle/NDK project):
   configurable ABI, min/target/compile SDK, build-tools, NDK path/version
   and ndk-build job count; API 21 / arm64-v8a + x86_64 defaults; the
   `GameActivity` manifest accepts all common configuration changes
   (`uiMode`, `density`, `fontScale`, `locale`, `colorMode`, `mcc`/`mnc`, …)
   so late-boot system configuration updates do not relaunch/recreate the
   game Activity and lose its native thread.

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
and emits `metrics.json`.

## Platform support and limits (this tree)

- Supported ABIs: `arm64-v8a` and `x86_64`.
- Minimum SDK 21 (Android 5.0); default target/compile SDK 34 (Android 14).
- Linux x86-64 emulator validation is automated in CI (x86_64 APK); the
  arm64-v8a APK is built and audited, and is the physical Android 13+
  device artifact.  No physical-device run is claimed by the build.
- Experimental/opt-in track: do not treat an APK build or emulator run as
  independent Quality Lab acceptance.
