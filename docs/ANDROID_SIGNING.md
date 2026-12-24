# Android release-signing evaluation (no keys committed, nothing published)

Status: **evaluation only**.  All APKs produced by the current Android track
are debug-signed debug builds (or the `--mode release` validation build,
which is still signed with a locally generated debug keystore and recorded as
`"signing": "debug"`).  No production keystore, password, alias or release
artifact is stored in this repository, and no APK/tag/publication has been
created.  This document records what would be required before publication;
it does not claim a release-ready signing process.

## Current state and evidence

- Native and conventional APKs are built by
  `compiler/interop/love/android/love_android_build.sh` and verified with
  `apksigner verify` plus `audit_love_android.sh` (signature verifies, zip
  integrity, exact ABI, no Lua interpreter/VM/bytecode/source, source marker
  absent, AOT identity present).
- In debug mode Gradle signs with the standard debug signing config.  In
  `--mode release` the script creates `$BUILD_DIR/android/luanc-debug.keystore`
  (`CN=Android Debug`, store/key password `android`) if absent and signs after
  `zipalign`; metadata says `"signing": "debug"`.  This is useful only for
  release-build validation, **not** for distribution.
- `love-android.json` records APK size/SHA-256, every packaged native library
  hash, ABI, SDK/NDK/Gradle versions, LÖVE/love-android commits, AOT runtime
  identity/signature and signing mode.  Because the debug keystore is
  regenerated per build/machine, APK bytes are not reproducible across
  machines even with identical inputs; reproducible provenance is the exact
  input pins + metadata hashes, not a universal APK hash.
- The CI workflow `.github/workflows/love-android.yml` is isolated to
  `feat/love-android-native`, uploads APK artifacts as workflow artifacts
  (no GitHub Release/package registry publication), and has not been merged
  to `main`.

## Trust boundaries relevant to signing

- The APK carries the authentic upstream love-android Java/Activity/SDL2
  layer plus `liblove.so` (LÖVE 11.5 + pinned LuaNC runtime/SDK/AOT code).
  `assets/` contains data only; there is no Lua source/bytecode/interpreter.
- The debug certificate and `run-as`/ADB access are development/validation
  mechanisms.  A debug-signed APK must not be represented as a hardened
  production build or uploaded to a store.
- Java/manifest patches are limited to the documented Android integration
  patch in `compiler/interop/love/android/patches/` (`packaged assets`,
  `configChanges` protection for the Activity thread, project/toolchain
  properties).  There are no secrets embedded in the app or manifest; the
  fixture requests no runtime permissions.
- System WebView/OS trust, upstream LÖVE/SDL vulnerabilities and the
  separate LuaNC runtime findings remain in scope for their owners:
  **SEC-007 (High)** and **SEC-008 (Medium)** are CONFIRMED open for the
  standalone LuaNC direct-JIT/close candidate evaluated by Q12
  (`007d5f4`); this branch does not change LuaNC runtime sources, DYNABI 6
  or its signature `e15efcb726b4e995`, and does not claim to fix them.
  Strict LuaNC AOT/Native Dynamic remain rejected by Quality Lab; this
  Android portability track is experimental/opt-in and is not an independent
  security or acceptance verdict.

## Proposed controlled release-signing gate (not yet executed)

Before any APK is published or merged as release:

1. **External key custody**: generate/import an Android release keystore
   outside the repository, stored only in an approved secret manager/CI
   secret (base64-encoded keystore, store/key passwords, alias).  Never commit
   `.jks`/`.keystore`, passwords, screenshots or logs containing them; do not
   reuse the debug key or `android` password.
2. **Explicit release mode only**: a release build must require the secret
   store environment/flags and fail closed if missing; `MODE=release` must not
   silently fall back to a debug keystore for published artifacts.  Sign the
   release APK/AAB after `zipalign` with the release alias, using a build
   policy that strips debug symbols from the published artifact while
   keeping a private mapping in a protected artifact store.
3. **Certificate and manifest verification**: record
   `apksigner verify --print-certs --verbose` (certificate SHA-256) in
   provenance; verify `android:debuggable=false` from the built manifest,
   target/min SDK, permissions and exact ABI; confirm `liblove.so` exports
   and AOT audit still pass for the release artifact.
4. **Provenance binding**: publish `love-android.json` with engine/upstream
   commits and tarball hash, compiler/runtime/header identities, NDK/SDK/
   Gradle versions, library/APK hashes, certificate fingerprint and build
   source commit; regenerate at the release tag (any docs commit changes tar
   hashes).  Record the private keystore custody owner without recording key
   material.
5. **Independent gates**: physical ARM64 device validation logs using
   `tests/love_android_device.sh` with `device_kind=physical`, functional
   coroutine/JNI probe and repeated benchmark evidence; a controlled
   release-signing rehearsal on a non-published branch; and the owner's
   explicit authorization for any tag/merge/push of release artifacts.  No
   release can claim Quality Lab acceptance or closed SEC-007/SEC-008 until
   the separate security/quality fronts provide a new independent verdict.

Until all gate items are executed and evidenced, the current debug-signed
APKs remain development/validation artifacts only.
