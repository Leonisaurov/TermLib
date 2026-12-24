# Portability matrix

"Compiled" never implies "validated" (the same rule as the LuaNC status
page).  Heavy or foreign platforms run only in CI; see
`.github/workflows/luanc-interop.yml`.

| Platform | SDK compiled | Module compiled | Executed | Validated | Evidence |
| --- | --- | --- | --- | --- | --- |
| Linux x86-64 (gcc 14, clang) | yes | yes (LuaFileSystem, LPeg, examples) | yes | yes | local: interop runner 17/17, lfs suite `Ok!`, LPeg suite, ASan+UBSan (17/17 with `detect_leaks=1`), GC stress 1/50/500 |
| Linux ARM64 (GNU) | CI | CI | CI (QEMU user) | emulated only | `cross-aarch64` job: the whole interop suite runs under QEMU (functional execution of the SDK, not hardware); the authentic LOVE engine on ARM64 is not built yet |
| Android / Bionic ARM64 | CI (NDK) | CI (lfs.c) | no | no | `android` job: compile only; an ARM64 GNU/Linux run is not Android |
| macOS (arm64, clang) | CI | CI | CI | CI only | `macos` job (green): 17/17 on arm64 |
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
4. **The ARM64 LPeg failure was Native Dynamic, not code generation**
   (root-caused in I3): the failing assertion compiles a chunk at run time
   (`loadstring`), which needs a usable `LUANC_BIN`.  On macOS the dynamic
   module was linked with ELF flags (`-Wl,-Bsymbolic`, unknown to ld64); under
   QEMU the guest compiler could not be exec'd by the host shell that
   `system()` starts.  Reproduced on x86-64 by running the same suite without
   `LUANC_BIN`: same message at the same line.  Fixed by linking a Mach-O
   bundle with `-undefined dynamic_lookup` and by wrapping `LUANC_BIN` in the
   QEMU runner; both jobs are green.  The misleading error position seen
   during the investigation (22 lines before the failing call) was a
   separate emitter bug and is fixed in I3.

## I4 status

- **Linux x86-64**: fully exercised - SDK suites, the authentic libraries,
  the LÖVE engine (L1/L2/L3) and the external corpus run here.  L3 was
  verified with three consecutive processes and their restarts, matching
  conventional LÖVE 11.5.
- **Linux aarch64 (QEMU)**: the interop suite runs; the LÖVE engine is not
  built there (no engine job for it).  The lume suite's dynamic `load` now
  goes through the QEMU runner like the LPeg one.
- **macOS (clang)**: the interop suite runs.  Nothing LÖVE-specific.
- **Windows (MinGW)**: compile only, unchanged (execution not audited).
- **Android (NDK)**: compile only, unchanged (execution needs device
  infrastructure owned by the main LuaNC agent).

The corpus script is a CI/desktop tool (bash, Xvfb, xdotool): it documents
how a game is checked, it is not part of a shipped game.
