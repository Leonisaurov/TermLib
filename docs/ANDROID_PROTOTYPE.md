# Android application prototype (experimental)

Status: **executable NativeActivity prototype verified in a local Android 14
emulator; Android LÖVE Native is not implemented.**  This page records the
capability assessment and the reproducible prototype
(`compiler/interop/android/`).  It does not claim general Android
application support, physical-device coverage or a LÖVE Android distribution.

## What exists today

| Capability | Evidence | Interpretation |
| --- | --- | --- |
| NDK cross-compilation of the LuaNC runtime/SDK | `luanc.yml` `cross-android` and `luanc-interop` `android` jobs compile `luanc_rt`/SDK/`lfs.c` for Bionic; `luanc-interop` run `51515845512` (I5) green | compile-only (QEMU-user Bionic runs of LuaNC artefacts are not an Android app) |
| Native Android **application** with AOT Lua | `compiler/interop/android`: APK manifest (NativeActivity, `hasCode=false`), NDK clang build of runtime + SDK (`lnc_api.c`, `lnc_aux.c`) + `host.c` + `android_native_app_glue` + LuaNC-generated AOT C units; `aapt2`/`zipalign`/`apksigner` | **built and executed in the local Android 14 x86_64 AVD** (emulator 37.2.12) |
| Emulator execution log | `tests`/logcat: `NativeActivity starting`, `luanc-android-aot-ok`, `sum=55`, `LuaNC Android AOT exit=0` | real `android.app.NativeActivity` run; the Lua program is AOT-compiled with `luanc.driver`/emit and called via `lnc_aot_run`; no interpreter/bytecode |
| Multi-ABI packaging | `build_apk.sh x86_64 arm64-v8a` builds both `lib/<abi>/libluanc_android.so` (296K / 290K) in one signed APK; combined APK executed in the emulator (`3eedbc0d...`, local artifact) | NDK 29 clang cross-link works for both ABIs; only x86_64 AVD was executed |
| Physical devices | not available in this environment (`adb devices` empty; local AVD only) | not claimed |

This closes the gap "compile-only is not an application": the prototype is a
real signed APK with a NativeActivity that loads `libluanc_android.so`, creates
a LuaNC state, registers a C `print` closure that logs to logcat, runs the
AOT-compiled Lua program (two modules; helper summed 1..10 and printed 55),
and finishes with exit code 0.

## What the NDK support is and is not sufficient for

Sufficient today:
- compiling and linking the C11 LuaNC runtime and SDK adapter against Android
  Bionic with NDK clang (no Java/JNI needed for a pure native activity);
- C AOT output from LuaNC (`use lnc_aot_run` multi-unit embedding, per-state
  constant pools);
- APK packaging/signing with SDK build-tools (`aapt2`, `zipalign`,
  `apksigner`, debug keystore).

Not yet implemented / required for a production Android app or LÖVE Native:
- **Runtime/packaging requirements**: an Android build target in `tools/dist.lua`
  (APK/AAB assembly, manifest/versioning, asset packaging via the Android
  asset manager), ABI selection/universal APK policy, release signing,
  `android:hasCode` Java/Kotlin activity if platform APIs or Play services
  are needed, and a `NativeActivity`/`GameActivity` loop with lifecycle
  (pause/resume, input, soft keyboard).
- **LÖVE Native Android**: SDL3/GameActivity or NativeActivity port, EGL/
  GLES/Vulkan context, OpenAL/AAudio, touch/gamepad input, APK asset access
  (PhysFS Android), and packaging the authentic engine `.so` per ABI.  The
  current C++ engine jobs are Linux/macOS/Windows only; a LÖVE Android APK
  must not be claimed from this prototype.
- **Device validation**: only the x86_64 emulator was executed here (ARM64
  APK built, not run on an ARM64 AVD/device); a physical Android device
  matrix, Android version matrix and Play/APK size constraints remain
  unvalidated.

## Reproduce

```sh
# build arm64-v8a + x86_64 signed APK (host Lua for gen_aot.lua)
bash compiler/interop/android/build_apk.sh /tmp/luanc-android x86_64 arm64-v8a
# run in an existing AVD (headless KVM emulator; local AVD Android14)
bash compiler/interop/android/run_emulator.sh /tmp/luanc-android/termlib-love-android.apk Android14
```

Local artefact hashes (not committed binaries): combined APK
`3eedbc0d7b67b6bceb0b3f92a2eeffc5a5c84f9fe06d6098bf47921cff56752f`;
x86_64-only `fc9404612b3afa1cb8124365269d1a64afe7e9b1c09831d05754a864ee1625f7`;
arm64-v8a-only `eb52bc93085e790a51d5783b1eb47f232264f14dd546d07f812a6246eee78da5`
(includes the local debug key `--ks` per build directory; signing is not
reproducible across directories until a release key policy exists).

## Proposed Android emulator CI prototype

A CI job should mirror the local run: ubuntu-latest with Android SDK
cmdline-tools, `emulator`, `platform-tools`, `aapt2`/`apksigner`, NDK 29,
system image `system-images;android-34;google_apis;x86_64`, an AVD created
with `avdmanager`, `/dev/kvm` enabled, then:

```yaml
- run: bash compiler/interop/android/build_apk.sh out x86_64 arm64-v8a
- run: bash compiler/interop/android/run_emulator.sh out/termlib-love-android.apk ci34
```

Wiring this job into `luanc-interop.yml` is deliberately left as the next
portability step until the main native ecosystem gates are green; it must be
reported separately from Linux/macOS/Windows LÖVE Native and from the
compile-only NDK job.  No APK is published.
