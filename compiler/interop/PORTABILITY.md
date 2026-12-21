# Portability matrix

"Compiled" never implies "validated" (the same rule as the LuaNC status
page).  Heavy or foreign platforms run only in CI; see
`.github/workflows/luanc-interop.yml`.

| Platform | SDK compiled | Module compiled | Executed | Validated | Evidence |
| --- | --- | --- | --- | --- | --- |
| Linux x86-64 (gcc 14, clang) | yes | yes (LuaFileSystem, LPeg, examples) | yes | yes | local: interop runner 17/17, lfs suite `Ok!`, LPeg suite, ASan+UBSan (17/17 with `detect_leaks=1`), GC stress 1/50/500 |
| Linux ARM64 (GNU) | CI | CI | CI (QEMU user) | emulated only | `cross-aarch64` job; not hardware. The authentic LPeg suite currently fails at `test_core.lua:484` (open, ARM64-only) |
| Android / Bionic ARM64 | CI (NDK) | CI (lfs.c) | no | no | `android` job: compile only; an ARM64 GNU/Linux run is not Android |
| macOS (arm64, clang) | CI | CI | CI | CI only | `macos` job; same LPeg failure on arm64 (open) |
| Windows x86-64 (MinGW) | CI | no | no | no | `windows` job: SDK objects compile; the runtime's Windows path is not audited |

## Portability requirements in the code

- The SDK is C11 with no OS-specific code.  `_Alignof(max_align_t)` and
  `offsetof` come from `<stddef.h>`.
- `lua_Integer` is `int64_t` and `lua_Number` is `double` on every target,
  matching the runtime's value representation.
- Light userdata store a C pointer in the value union; `intptr_t` is used
  when a C function pointer is stored in an integer upvalue.
- The adapter has no assumption about the pointer width beyond the C
  standard.  32-bit targets are not validated.
- LuaFileSystem is the portability probe for modules: its own source has
  POSIX and Windows branches, so compiling it for Bionic and MinGW exercises
  the SDK headers in both environments.

## Known platform gaps

1. Windows execution of the runtime is not audited (upstream LuaNC status),
   so interop there is compile-only.
2. Android execution needs Termux/device infrastructure owned by the main
   LuaNC agent; the interop CI only proves Bionic compilation.
3. macOS is exercised entirely in CI (no local machine).
4. **Open ARM64 finding**: on macOS arm64 and aarch64 under QEMU the
   authentic LPeg suite aborts at `test_core.lua:484` (`attempt to call a nil
   value`); the same tree passes on Linux x86-64.  Both failing platforms are
   ARM64, so a code-generation or runtime assumption is suspected (signedness
   of `char` is a classic candidate).  It is not root-caused and it is not
   attributed to the GC fixes in `RUNTIME_GC_REPORT.md`.  Reproduced locally
   under QEMU with `CC=aarch64-linux-gnu-gcc ... lua5.4 compiler/tools/luanc.lua
   build compiler/interop/examples/lpeg/luanc.project.lua && qemu-aarch64 -L
   /usr/aarch64-linux-gnu ./lpeg_test`; UBSan (`-fsanitize=undefined`) reports
   nothing before the failure, and ASan cannot run under this QEMU setup
   (shadow-memory crash at startup).
