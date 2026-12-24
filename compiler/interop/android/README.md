# Android NativeActivity prototype (experimental)

Minimal reproducible Android application that embeds the LuaNC runtime and
SDK and executes a LuaNC **AOT-compiled** Lua program in a real
`android.app.NativeActivity` APK.  It contains no Lua interpreter, LuaJIT or
bytecode loader: the Lua program is compiled to C by LuaNC (`gen_aot.lua` via
`luanc.driver` + `luanc.backend.c.emit` with the multi-unit AOT entry
`lnc_aot_run`), linked into `lib/<abi>/libluanc_android.so`, and executed by
`host.c` with `lnc_newstate`/`lnc_openlibs`/`lnc_aot_run`.

## Build

```sh
# Both arm64-v8a and x86_64 (default), with the Android NDK and SDK:
bash compiler/interop/android/build_apk.sh <out-dir> [<abi>...]
```

The build needs `ANDROID_NDK_HOME`/`ANDROID_HOME` (or the standard SDK/NDK
locations), `aapt2`, `zipalign`, `apksigner`, `keytool`, `zip` and a host Lua
interpreter for `gen_aot.lua`.  It generates the APK manifest (no Java code,
`hasCode=false`), compiles the runtime, SDK (`lnc_api.c`, `lnc_aux.c`), host
and `android_native_app_glue` with the NDK clang for the requested ABIs, and
signs the APK with a local debug key.

## Run

```sh
bash compiler/interop/android/run_emulator.sh <apk> [<avd>]
```

Starts a headless emulator (`-no-window -no-audio -gpu swiftshader_indirect`),
installs the APK, launches the NativeActivity and verifies these logcat
markers from the AOT program (computed in Lua and printed through a C `print`
closure):

```
luanc-android-aot-ok
sum=55
LuaNC Android AOT exit=0
```

Local verified execution (Android 14 x86_64 AVD, emulator 37.2.12):

```
I LuaNCAndroid: NativeActivity starting
I LuaNCAndroid: luanc-android-aot-ok
I LuaNCAndroid: sum=55
I LuaNCAndroid: LuaNC Android AOT exit=0
Android NativeActivity prototype: LuaNC AOT program executed and exited 0
```

## What this proves and what it does not

Proven: the LuaNC C runtime, Native SDK adapter and an AOT-compiled Lua
program cross-compile with NDK 29 clang for `x86_64` and `arm64-v8a`, link as
an Android shared library, are packaged in a signed APK, and execute inside a
real Android emulator as a NativeActivity (no interpreter or bytecode).

Not proven: physical Android device/version matrix, Google Play packaging,
graphics/audio/gamepad capabilities (this prototype is a headless logic
application and does not open a surface), or a LÖVE Native Android APK.
`luanc.yml`'s Android Bionic job is compile/QEMU-user evidence, not Android
application execution; this prototype is the executable application
prototype on top of that support.
