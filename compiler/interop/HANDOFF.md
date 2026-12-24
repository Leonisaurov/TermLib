# Handoff - LuaNC Interop (I1 -> I2 -> I3)

Integration status: the I5 source tree was migrated onto DYNABI 6 and
integrated into `integration/g10-luanc` (final code commit `eb797c0`;
runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c`).
Focused Q11 independent validation by the Quality Lab at `eb797c0`
(`feat/quality-lab` `36bd7b5`, pin/workflow `ebbf958`; runs `51597901696` and
`51597911609`) passed: Interop gcc/clang 25/25 each, ASan/UBSan 25/25 with
and without GC stress 50, install/relocate 8/8, artifact audit, and
independent LÖVE Linux x86-64 L1/L2/L3/video/joystick/portable-package;
QA-033 and QA-034 were corrected with executed evidence, QA-003/035/036
remain open.  Statements below about DYNABI 4 describe the pre-integration
source branch checkpoint.

Branch `feat/luanc-interop`, worktree `../TermLib-interop`.  I1 was based on
`origin/feat/lua-native-compiler` at `34a754e` (G5 checkpoint); I2 reconciled
the branch with G6 `82073ee` (merge `02dd8f0`); I3 merged the latest LuaNC
checkpoint `94ea4e4` (G7 plus the Quality Lab campaign and the GC fixes), so
there is one runtime, not two.

## I4.0 - reconciliation (read before the I4 record)

- Merged `origin/feat/lua-native-compiler` at **`c57a815`** (12 commits:
  G8 runtime work, standard modules through `require`, string.pack/sort/%q,
  `<close>` conformance, QA fixes, new differential cases).  One conflict,
  in `driver.lua`: the module-resolution branch now combines upstream's
  `preloaded` set (standard modules) with this branch's `runtime_modules`
  (native modules preloaded by the executable).
- Consulted, not merged (other agents' in-progress work): the integration
  branch `origin/integration/g10-luanc` (`5019548`, 137 commits over main:
  G10/G11/G12 distribution, resolver and corpus) and the Quality Lab branch
  `origin/feat/quality-lab` (`a5aec18`) with the `quality-*` tags.  Their
  runtime files are older than `feat/lua-native-compiler`'s, so the compiler
  branch is the runtime of record; nothing from them is duplicated here.
- Verified after the merge: compiler 94/94, differential 30/30, interop
  17/17 (the runtime keeps the `LNC_INTEROP` hooks and the merged GC work).
- A second merge took `fee385c` (utf8 positions, `%p`, the official-suite
  dynamic load, ephemeron tracing).  It is clean, but the differential suite
  now reports `16_io_utf8`, `19_weak` and `31_eph` as different from PUC:
  **they fail identically on `origin/feat/lua-native-compiler` itself**
  (checked on an extracted copy of that tree), so they are the runtime
  owner's open GC work (ephemeron convergence), not a regression of this
  branch.  Compiler tests 94/94, multistate 2/2.

## I3 state

- **Run 50757016890 reviewed** (I3.0).  Five jobs green, three red:
  - *macOS and cross-aarch64*: the authentic LPeg suite aborted at
    `test_core.lua:484`.  Root cause: that assertion compiles a chunk at run
    time (Native Dynamic) and `LUANC_BIN` was unusable in those environments -
    the Mach-O module was linked with ELF-only flags (`-Wl,-Bsymbolic`), and
    under QEMU the guest compiler could not be executed by the host shell that
    `system()` starts.  Reproduced on x86-64 by running the suite without
    `LUANC_BIN` (same message, same line).  Fixed (Mach-O bundle with
    `-undefined dynamic_lookup`, `LUANC_BIN` wrapped in the runner,
    `g++-aarch64-linux-gnu` installed); both jobs are green in run
    50887327777.  A separate line-attribution finding remains (the message
    points 22 lines before the failing call).
  - *LOVE Native*: the job passed the AOT smoke test and the engine build,
    then exited 124.  Cause: `xdotool search --sync` timed out after 30 s and
    `set -e` aborted the script through the command substitution before any
    diagnostic.  The script now polls with a 90 s deadline, pins
    `SDL_VIDEODRIVER=x11`, and dumps the game's output, the X window tree and
    the Xvfb/openbox logs on failure; logs are uploaded.  Green in run
    50887327777.
- **LÖVE Native L2** (`examples/love_native2`, `love/love_native_l2.sh`):
  a second original game exercising images, quads, two font sizes, a canvas,
  a shader, a camera transform, audio effects and music, `love.physics`
  with contact callbacks, keyboard, mouse, window resize and a persisted
  high score.  CI drives it with xdotool (keys, mouse, click, resize to
  800x600), validates every capability in the state log, runs it twice to
  prove the saved score is loaded, and runs the same game under conventional
  LÖVE as the reference.  The assets are generated deterministically
  (`love/make_l2_assets.lua`, PNG and WAV written from scratch) and CI
  compares the committed files with their generator.
- **AOT project manifest** (I3.2): `love.project.lua` (format
  `luanc-love-project` v1) declares the entry point, modules (pinned or
  discovered), assets (hashed), engine identity and commit, runtime mode
  (strict only), target and optimize level.  `tools/love_aot.lua` validates
  it (unknown fields and non-reproducible paths are errors with the reason),
  resolves the engine snippets from the pinned tree, and emits a registry
  that is byte-identical across runs; the build identity is embedded in the
  executable and checked by the audit.
- **Packaging** (I3.4, `PACKAGING.md`): `love/package_love_native.sh`
  assembles the system shape and the portable directory (own libraries plus
  a launcher); the build has no build-tree RUNPATH, and CI runs the packaged
  game from its own directory with a fresh `HOME`.
- **SDK evolution** (I3.6): the AOT bridge is associated with a runtime
  state instead of the process, coroutine API states root their threads and
  are freed when the state closes, and `host_test` embeds two independent
  states (references and finalizers per state, one closed while the other
  keeps working).  `CAPI_MATRIX.md` records the exact status.

- **Adversarial review** (critico subagent, I3): one confirmed leak (a
  coroutine's API state was only freed at state close and its thread was
  rooted forever) and several smaller findings were fixed: the API state
  is now released by a runtime hook when the collector frees the thread,
  empty path components are rejected, the audit no longer aborts on a
  missing comment, the portable package leaves the Mesa stack to the
  machine, the VM-symbol check covers every PUC prefix, and the L2 log
  carries measured evidence (font width, quad viewport, shader uniform,
  canvas pixels) instead of flags.

## I4.2 - engine threads (verified)

`love.thread` reaches a point where a thread state runs compiled modules:

- **Patch** (`love/patches/0001-luanc-native.patch`): `LuaThread.cpp`
  initializes the AOT registry in every thread state (`lnc_aot_setup`),
  preloads the engine modules a thread requires (no C searcher exists in this
  runtime), and takes the thread body from the registry instead of parsing
  source; `wrap_ThreadModule.cpp` resolves `love.thread.newThread("file.lua")`
  to the compiled module when the source file is not on disk (strict AOT).
- **Per-state AOT pools** (I4.1) are what make this possible: four worker
  states share the machine code and own their constants.
- **L3 fixture** (`examples/love_native3`): four workers over request/result
  channels, a named channel, one failing thread (getError + threaderror), the
  workers stopped and joined, and a self-restart that is detected on the
  second boot.  `love/love_native_l3.sh` drives the native binary and the same
  source under conventional LOVE and checks every value in `run.log`.
- **Verified** in this session on a locally built engine (LÖVE 11.5 + the
  SDK, Xvfb): three consecutive native processes, each with its restart,
  all pass every check in `run.log` (4 workers, 48 results, checksum 38024
  = the sequential sum, 98 = the named-channel reference, 4 stopped, error
  seen by `getError` and by the `threaderror` callback), and conventional
  LÖVE 11.5 agrees on the same values.  The first run found what a smoke
  test would have hidden: the game hung in `Channel::demand` because every
  thread body received the traceback function as its first argument (see
  the runtime record below).

### Open findings

- ~~Error position attribution~~ (fixed): the emitter deduplicated
  `S->where` updates by line inside one function, but a callee overwrites
  the value; an error after a callback was reported at the callee's last
  line (LPeg's `loadstring` failure showed 484 instead of 506).  Every
  may-fail instruction now records its position; 93 compiler tests, 26
  differential tests and the LPeg case report the right line.
- **Continuations** (`lua_KFunction`): a continuation is accepted and the
  call completes without resumption.
- ~~The generated AOT registry is one state per process~~ (fixed in I4.1):
  the constant pools are per state now (`lnc_aot_pool` in the runtime,
  `S->aot_pools`), the machine code stays shared, and LÖVE's registry
  initializes the engine snippets on every state (thread states included).
- LÖVE L1/L2 limits are listed in `love/README.md` (no run-time
  compilation in strict mode, thread/continuation semantics).

## I4 record - the runtime fixes LÖVE forced (verified)

Defects in the shared runtime, each reproduced and fixed with a reference
check, not just "it builds now":

- **`xpcall` handler passed as an argument** (`lnc_xpcall`): `args` is
  `[function, handler, arguments...]`, but the call forwarded the handler as
  the function's first argument.  `xpcall(f, h, 10, 20)` called `f(h, 10, 20)`.
  LÖVE's `lua_pcall` with the traceback function made every `love.thread`
  body receive it.  Fixed by shifting the arguments and keeping the handler
  out of the call; error path uses the saved handler.  Evidence:
  `xpcall(f, h, 10, 20)` now prints 2 arguments; the L3 game starts.
- **Dynamic-module bookkeeping leaked at close** (`lnc_closestate`): the
  32-byte nodes of the per-state `dynmods` list were never freed (LeakSanitizer
  in the lume suite).  The dlopen handles stay loaded by design; the nodes
  are freed now.  Evidence: lume 262/262 under ASan with no leak report.
- **A collection during a table set** (found by the GC-stress interop job,
  reproduced locally with clang ASan + `LUANC_GCSTRESS=50`): a fresh key or
  value held only in C locals was freed by the collector before the set
  used it (`lnc_hashvalue` read freed memory).  `lnc_state.gcstop` now pauses
  the collector around the table mutation in `lnc_rawset` (restored by the
  protected-call error path), and `debug.getinfo` roots its key/value pairs.
  Evidence: lume 262/262 under clang ASan with GC stress.
- **`short_src` lost the file name**: a source path longer than the buffer
  was cut at its end; `luaO_chunkid` keeps the tail for `@` names.  lume's
  `trace` test asserts the ".lua" suffix.  Evidence: lume 262/262.

Known, documented, not changed in I4: the message handler runs after the
erroring frames are unwound, so a `debug.traceback` inside it shows only the
handler's caller chain (reference Lua calls the handler before unwinding).

### CI state

Run **50963497801** on `9e300d8` is fully green: all eight jobs (interop gcc
and clang, macOS, cross aarch64 under QEMU, Windows and Android compile-only,
ASan + UBSan + GC stress, and LOVE Native with L1, L2, L3, the corpus and
video).  It is the first green LÖVE Native run of the I4 work.  `b1b0233`
adds the key-delivery and audit fixes the local rerun needed; its run is the
next one to read.  A full local pass of `ci_love_native.sh` after those fixes
is green end to end: L1 (3 key moves, paddle moved, poison rejected, audit
passed), L2 (verified, reference agrees), L3 (verified, reference agrees)
and video (native tell=13.12 nonblank, reference tell=12.80).

## I5.0 - consolidation (verified)

- Converged with the compiler owner's `fc7481b` (DYNABI 4 for the G8 state
  layout, debug.getinfo/upvalue/metatable probes, a C frame during error
  unwinding, utf8.char/load/gmatch fixes).  DYNABI stays
  `luanc-dynamic-4` in both the emitted code and the runtime.
- Merge resolutions kept both sides: the interop userdata metatable and the
  per-type metatables (with one slot for all numbers), the gcstop restore
  and the __close C frame, the owner's getinfo rework (the now redundant
  debug_setstr helper is gone), has_pools plus upvalue-name tables.
- Two findings from running the I4 suites against the merged tree, fixed
  with their regression proof: `emit_upnames` is emitted per unit (a
  multi-unit closure referenced an undeclared array; multistate 2/2), and
  the numeric metatable is shared by integers and floats (the owner's new
  07_meta probe; differential 33/33).
- After the merge: compiler 98/98, differential 33/33, multistate 2/2,
  dynamic 5/5.

## I5.1 - LuaMake integration (implemented, verified locally)

The LOVE front-end from the integration branch (discovery, manifest,
engine/SDK diagnostics, module graph, plan) now executes:

- `luamake init --template love-native [dir] [--name N]` writes xmake.lua
  (`set_framework("love")` + `love_project{}`), the versioned manifest,
  conf.lua, a playable main.lua and a README.
- `luamake build|run|package` in a LOVE project (or `luamake love
  check|build|run|package`) compile the AOT registry with
  `<sdk>/tools/love_aot.lua`, link the authentic engine through
  `love/love_native_build.sh` (the same script ci_love_native.sh uses),
  run the game from an asset-only directory and assemble the portable
  package.
- A relocated, installed SDK prefix works: install_sdk.sh installs the
  compiler library the tools drive (share/luanc/src), the runtime and the
  SDK CMakeLists.txt; love_aot.lua finds the compiler in both layouts; the
  engine patch resolves the runtime include from <sdk>/runtime.

Verified locally from an installed SDK moved to another directory, with a
game project outside the repository: init, check, build (registry + engine
relink), run (window renders, Escape exits 0) and package (run.sh, engine
library, bundled dependencies).

Incremental behaviour, measured on that project (build log inspected):
- second build with no changes: the AOT registry is not rewritten and
  nothing recompiles;
- one Lua module changed: the registry is regenerated and recompiled;
- a declared asset changed (and adding the declaration): recompiled, because
  the asset hash is part of the registry identity;
- the SDK reinstalled at a new location: recompiled against it (the prefix
  is relocatable);
- a project path with spaces: build and package both succeed;
- the packaged game, copied outside the tree, runs (`run.sh`, exit 0).

The incremental run found two real bugs, fixed: `love_native_build.sh` picked
a previous package's copy of `love` from the build tree as its output (the
package directory is now excluded), and `love.library_path` could put the
packaged libraries before the build's own.  The CI LOVE job exercises the same
`love_native_build.sh`; `LUAMAKE_LOVE.md` records the acceptance state.

### GC race in threaded states (I5: the SDK list race fixed)

Reproduced locally with the L3 fixture under `LUANC_GCSTRESS=50`: a run dies
with `lua: attempt to call a string value`.  Three real missing roots were
fixed on the way (`lnc_rt.c`): the running closure `fr->cl` in the current
thread's frames, the same in `lnc_markthread` for every other thread, and
the `xpcall` message handler held only in a C local across the protected
call.  They were correct fixes but the failure came back (0/20, 0/20, then
3/24 under GC stress).

The residual race is in the **SDK**, not the core runtime: `lnc_api.c` keeps
two process-wide lists (`lnc_aot_entries`, the per-state AOT registry
bridge, and `lnc_apithreads`, the API state of each coroutine) and every
`love.thread` state runs on its own OS thread, so unsynchronized
set/drop/push operations lost entries.  A lost entry makes
`lnc_sdk_push_aot` fail, `luax_runwrapper` falls back to
`luaL_loadbuffer`, and its error string is then called as a chunk - exactly
the observed message (the diagnostic build showed `set_aot_open state=X`
followed later by `push_aot failed: state=X has_open=0` for
`script:Data.lua`).

Fixed with one mutex around every access to both lists (pthread mutex on
POSIX, SRWLOCK on Windows); the lock is never held across a call that can
run the collector (`open` is called outside it), so it cannot deadlock
against a GC step.  Evidence after the fix: 24/24 L3 runs under
`LUANC_GCSTRESS=50` (it failed about one in eight before) and the full L3
script passes (three native runs with restart, conventional LOVE reference
agreeing, AOT audit).

The three root fixes are still runtime-owner material for review; the list
race was the SDK's.  An adversarial review (critico, static) agreed the lock
covers every access with no deadlock, and asked for three things, now done:
the CI stress loop runs 100 L3 processes (each booting twice) instead of 8,
so the old rate (~1 in 8) would show with probability ~1; the invariant the
lock depends on (one OS thread enters a state at a time) is documented in
`lnc_api.c`; and the causal attribution below is stated as supported by the
diagnostic, not proven - the lock removes a real race and the failure no
longer reproduces, which is not the same as a proof that it was the only
one.  Reproduce the stress run with:

    cmake -S <love-src> -B <build> -DLUANC_AOT_SOURCE=<l3 registry>
    LUANC_GCSTRESS=50 HOME=$(mktemp -d) timeout 300 <build>/love <empty game dir>

### CI state (I5)

**Full matrix green in run 51511073378 on `9c682b9`** (11 jobs): LOVE Native
Linux x86-64, native Linux ARM64, Windows x86-64 distribution and macOS
arm64; interop gcc and clang; ASan + UBSan + GC stress; QEMU aarch64; the
Android and Windows compile jobs; and the macOS interop suite (after a
rerun of a job GitHub had cancelled in the arm64 runner queue, a capacity
incident, not a product result).

Run **51245312991** on `bcf27bf` has the LOVE Native (Linux) job **green**:
L1 (`input: 3 key moves, paddle 270.0 -> 439.4`), L2, L3 (threads, channels,
thread errors and restart verified) and the new `L3 stress: 8 runs under GC
stress passed`, plus corpus, video and joystick.  It is the first green LOVE
run since the GC work, and it is the evidence that the multithreaded failure
does not reproduce after the SDK list lock.  The Windows LOVE job of that
run still failed (the AOT tool's `io.popen` on MSYS2, fixed after it).

The LOVE Native job on `3c57b36` (run 51017017571) passed L1 and L2 and
failed in L3 native run 2 with the race above.  Every other job of the
matrix is green.  The list race is fixed; the run of the next checkpoint
decides the LOVE job.

Run 51238860101 on `f137cab` (the list-race fix) failed in L1, not L3: the
window was only found by class after the 240 s title deadline and one Right
key of the burst was lost (`keys=4 moves=2`).  The harness now accepts the
class as soon as it appears, waits 3 s for love.load, re-finds and re-focuses
the window (setMode can replace it) and sends the keys with larger gaps.
The pass criteria are unchanged.

Run **50974525321** on `f618c79` had six green jobs and two failures, both
fixed with a cause:
- *LOVE Native*: `love_native_build.sh: Permission denied` (exit 126).  Git
  recorded the file as 100644 although the working tree had it executable;
  it is now 100755, and `ci_love_native.sh` invokes it as `bash <script>`
  like LuaMake does, so a checkout without the executable bit still works.
- *ASan + UBSan + GC stress*: lume hit a heap-use-after-free.  Two general
  memory bugs, both reproduced locally under clang ASan + `LUANC_GCSTRESS=50`
  and fixed:
  - `debug.getinfo` passed two fresh strings (key and value) to one set; a
    collection during the second allocation freed the first.  `debug_setstr`
    roots both around the set.
  - `lnc_call` rooted its arguments only around the entry collection: a
    closure held in a plain C array (the generated `main`'s base) could be
    freed during the call, and `debug.getinfo` then read a dead frame.  The
    arguments are now rooted for the whole call when the base is not on the
    runtime stack (the protected-call paths drop the roots on error).
  Evidence: lume 262/262 under ASan + UBSan with GC stress, and the new
  `examples/gcstress` regression (20000 getinfo rounds with string churn).
- *ARM64 Android Bionic (Termux, QEMU)*, run 50974525345: two LuaMake LOVE
  tests assumed host tools.  The git-pin test now skips without git, and the
  stub executable is the host's real `true` binary (Android has no /bin/sh;
  its libc uses /system/bin/sh).

### I5.4 - lazy AOT pools (verified, benchmarked)

A function creates its constant pool on first use instead of a state
initializing every pool of the program when it opens the registry (D-016).
Pools stay per state, rooted at creation and freed at close; Native Dynamic
keeps eager process-wide pools (bound to its host state by design).  Thread
create+join: **684 -> 349 us/op** (median of five alternating runs each;
`BENCHMARKS.md`).  Verified: compiler 98/98, differential 33/33, multistate
2/2 (independent states, close and restart), dynamic 5/5.

### I5.5 - multimedia

- Video (L4): the fixture now rewinds and plays again, and the runner checks
  that `tell` restarts (`replay=true`, before 0.20 -> after 0.01) in both the
  native and the conventional run; the script also derives LD_LIBRARY_PATH
  from the build tree when run alone.
- Streaming audio: L2 logs `music_tell` and the check requires it to advance
  (1.52 s), in the native and the reference run.
- Gamepads: no virtual device exists in CI (no /dev/uinput, SDL virtual
  joysticks need application code), so they remain a physical-device item;
  this is stated, not hidden.

### I5.6 - Windows x86-64 distribution (pipeline implemented, CI pending)

The `love-native-windows` CI job builds the same pinned LÖVE 11.5 source with
MinGW-w64 under MSYS2 against the SDK, generates the L1 registry with
`--target-os windows --target-arch x86_64` (the identity names the real
target), packages the distribution and audits it; a PowerShell harness then
runs it from a fresh directory with a fresh `APPDATA`.

- Engine-side portability: on Windows `liblove` is a DLL and the executable
  cannot export symbols back to it, so the patch compiles the AOT registry
  into the DLL there (`LUANC_AOT_TARGET`); on Linux it stays in the
  executable as before.
- The SDK CMake no longer links `m` on Windows (it is part of the C runtime).
- The package (`package_love_native_windows.sh`) ships love.exe, liblove.dll,
  every MinGW DLL the executable needs (transitive closure, opengl32 always
  excluded), assets only in `game/`, the license texts of each bundled
  package with their versions, and `love-native.json` with size and SHA-256
  of every file.
- `audit_love_native_windows.sh` proves strict AOT on PE: PE32+, no Lua
  interpreter DLL, no PUC VM/LuaJIT symbols, no bytecode signature, no game
  source text, the AOT units in the engine and a manifest that matches.
- The runner has no GPU: Mesa's software opengl32 is copied next to the test
  run only, never into the package (drivers belong to the machine, like the
  Linux package).
- Input: the harness posts WM_KEYDOWN/WM_KEYUP for Right x3, P and Escape to
  the game window and requires the game's own log (the paddle moved, the
  strict-AOT loader probe rejected, clean exit) plus the screenshot.

State: the engine builds, the package assembles with every MinGW DLL, the
manifest matches and the PE audit passes in CI on real PE binaries.  The
game now runs on the headless runner: with `LP_NUM_THREADS=0` the software
rasterizer initializes (without it `SDL_GL_CreateContext` hangs inside
Mesa's thread pool), renders and writes its log; the PowerShell run opens
`LOVE Native - L1`, takes focus (AttachThreadInput), receives the posted
keys (P and Escape reached the game: `poison=rejected`, `reason=escape`).

Two Windows-only runtime/tooling defects found on the way and fixed:
- `lua_close` releases the main thread's "fiber" - after
  `ConvertThreadToFiber` that is the thread itself - and `DeleteFiber` on
  the running fiber is undefined: the game's window closed but the process
  stayed alive.  `lnc_thread_release_ctx` now returns the thread to itself
  (`ConvertFiberToThread`) instead of deleting the current fiber.
- posted arrow keys need the extended-key bit (bit 24) in `lParam`, or SDL
  reads the scan code as another key and LÖVE gets an unknown key name
  (`keys=5 moves=0`).  The harness sets it for VK 0x21..0x2E.

**Verified in CI, run 51464178652 on `141f4e7`**: the `love-native-windows`
job is green - `package: 31 files, 104M`, `audit: LOVE Native Windows
distribution passed`, the console build runs and `exited with 0`, the
packaged `love.exe` (run from a fresh directory with a fresh APPDATA and
Mesa's software driver, never shipped) opens `LOVE Native - L1`, takes
focus, and its own log reads
`reason=escape ... keys=5 moves=3 bounces=2 ... paddle=495.8 -> start 270.0
poison=rejected` - window, rendering, posted input and clean exit verified
(`LOVE Native Windows L1: window, rendering, input and clean exit
verified`).  The audit covers the PE32+ shape, no Lua DLL imported or
shipped, no Lua VM/LuaJIT symbols, no bytecode, no game source text, the
AOT units in the engine and a manifest matching every shipped file.  The runtime gained one portability guard for it:
Windows' pclose returns the exit code itself, so the POSIX wait macros get
a fallback there (`luanc_lib.c`).

Two Windows-specific causes were found and fixed on the way:
- MSYS2's SDL2 is sdl2-compat: it loads SDL3.dll at run time, which the
  import table does not show, so it is now copied explicitly.
- PE has no symbol interposition.  love.exe uses the Lua C API
  (luaL_newstate) and liblove only exported lnc_aot_setup, so the linker
  pulled a *second* copy of the SDK from the static library into the
  executable: two sets of runtime globals, and the fiber entry read a
  different `lnc_boot` than the resume that started it (segfault at
  `lnc_co_entry`, `co->S`).  liblove now exports all its symbols on
  Windows, so the executable uses the one runtime in the DLL.  ELF hid
  this because interposition makes the copies one.

### Next portability fronts (jobs added, pending CI)

- `love-native-arm64` on `ubuntu-24.04-arm` **verified** in run 51472234638 on
  `534da26`: the same engine sources, patch set and `ci_love_native.sh` as
  x86-64 - L1, L2, L3 with the conventional reference agreeing, 20 GC-stress
  L3 runs, video and joystick, and the strict-AOT audit passed on native
  ARM64 (an execution result, not a cross-compile claim).
- `love-native-macos` on `macos-15` **verified** in run 51498681792 on
  `4b4db11`: the authentic engine built from source against the SDK with
  Homebrew dependencies, the AOT L1 game ran (`reason=frames frames=120
  elapsed=0.806`), wrote its screenshot (6940 bytes) and exited cleanly, and
  the Mach-O strict-AOT audit passed (no Lua interpreter, no VM symbols, no
  bytecode, no game source text) - `LOVE Native macOS: engine, AOT registry,
  window, rendering and clean exit verified (input covered on
  Linux/Windows)`.  Synthetic input has no Accessibility-free counterpart on
  that runner, which the job states; a macOS package shape is the next step.
  Three fixes the macOS run forced: the AOT registry is compiled into
  `libliblove.dylib` (macOS refuses a dylib with undefined symbols, as PE
  refuses unresolved imports), Homebrew keg-only prefixes (`openal-soft`)
  are in `CMAKE_PREFIX_PATH`, and an unbuilt RPATH needs `DYLD_LIBRARY_PATH`.
  GitHub's macOS arm64 pool saturates: queued jobs can be cancelled after
  ~15 min with "not acquired"; the job is pinned to `macos-15`, which took a
  runner.

### D-016 under repeated runs

The L3 stress loop (`LOVE_NATIVE_STRESS`, 8 runs under `LUANC_GCSTRESS=50`
per CI run, each process booting twice) keeps the lazy-pool semantics under
observation after every change: it requires the threaded result to equal the
sequential one on each boot.  The 24/24 local runs recorded above used the
same fixture with the lazy pools.

### LuaMake commits for the main agent

The LuaMake side is separable from the runtime work: `5049515` (the LOVE
interface: luamake/love.lua, luamake/love_task.lua, the tasks/cli/project
hooks, tests/test_love.lua, tests/run.lua, docs/love-native.md), the
LuaMake parts of `05a3ff6` (test portability on Bionic - the integration
branch needs it for its Bionic job to go green) and the `luamake/love.lua`
no-op registry write of `8ea06f1`.  The aggregate diff for review:

    git diff 11d9287..feat/luanc-interop -- luamake/ tests/ docs/love-native.md

None of it touches compiler runtime sources; the runtime merges
(`5e90588`, `8698a62`, `7c5a79e`) are separate commits and are not needed
to integrate the LuaMake interface.

## I4.4 - external corpus and video

Video (L4): `examples/love_video` decodes a generated Ogg/Theora stream with
the engine's video worker, draws it into a canvas and reads the canvas back
(a non-black pixel), and checks that `tell()` advances.  Verified locally:
native `tell=0.41 nonblank=true`, conventional LÖVE 11.5 `tell=0.30
nonblank=true`; `love/love_native_video.sh` runs both, `ci_love_native.sh`
includes it.  Streaming audio was already covered by L2 (`newSource(...,
"stream")`); gamepads need a device and are documented as such.


Unmodified real games, pinned by commit, licensed by their own projects
(`corpus/README.md` has the table and the run instructions):

- `piXelicidio/locas-ants` (MIT): **runs**.  39 modules compiled, window,
  a 28k-colour frame, clean exit - no run-time compilation.
- `noooway/love2d_arkanoid_tutorial` 3-17 (MIT): **compiles** (44 modules,
  30 game); boots to LÖVE's error screen because the game targets LÖVE 0.9
  (`newSource` with one argument) - identical failure under conventional
  LÖVE 11.5, so it is not a Native difference.
- `lilybeevee/bab-be-u`: **does not compile**: it requires LuaJIT's `ffi`,
  a LuaJIT extension LuaNC does not provide.

What the corpus found in the tooling: a require name is not a path
(`libs.suit` is `libs/suit/init.lua`, `levels/sequence` and `levels.sequence`
are one file).  The registry registers every name a module can be required
by (dots, slashes, and the directory of an `init.lua`), and the compiler
compiles each file once - a second name aliases the same unit, while the same
chunk name with different source is an error.

## Delivered in I1

1. **Architecture** (`DESIGN.md`): three compatibility levels, research
   summary, alternatives with costs/risks, the adapter design.
2. **Native SDK** (`include/luanc/lnc.h`, `lnc_aux.h`): versioned public ABI,
   opaque `lua_State`, values, stack, strings/buffers, tables, C functions,
   closures/upvalues, protected errors, references, registry, userdata,
   module registration, GC-aware rooting.
3. **Userdata/resources** (I1.2): full and light userdata, metatables, user
   values, finalizers registered through the metatable, GC marking,
   resurrection, weak tables, state close. Runtime extension is guarded by
   `LNC_INTEROP` (`INTEGRATION.md` §2).
4. **Lua C API compatibility** (I1.3): stack-based adapter over the runtime
   plus the auxiliary library; `CAPI_MATRIX.md` records every function.
5. **Authentic modules** (I1.4): LuaFileSystem 1.9.0 (`146ab45`, MIT) runs
   its own `tests/test.lua` to `Ok!` on the LuaNC runtime, and LPeg 1.1.0
   (`759d3d7`, MIT) passes its own suite (truncated only before the `re`
   module section, which exceeds the compiler register limit).  Sources are
   unmodified; the only adaptations are documented in their provenance.
6. **Direct C interop** (I1.5): declarative AOT binding generator
   (`tools/bindgen.lua`) with a working libm example; no run-time parsing and
   no libffi dependency.
7. **Distribution** (I1.6): native package format and tool
   (`tools/nativepack.lua`) with ABI, toolchain identity, platform,
   dependencies and SHA-256 integrity (`DISTRIBUTION.md`).
8. **Portability/CI** (I1.7): `PORTABILITY.md` and
   `.github/workflows/luanc-interop.yml` (Linux gcc/clang, ASan+UBSan with GC
   stress, aarch64 under QEMU, macOS, Android NDK compile-only, MinGW
   compile-only).
9. **Audit**: `tools/interop_audit.lua` proves no Lua interpreter/LuaJIT/
   bytecode in an interop executable and that the AOT functions are machine
   code.
10. **LÖVE Native** (`LOVE_NATIVE.md`, `ROADMAP.md` §L): pinned research of
    LÖVE 12.0-dev `ad0304f` and Megasource `14937cd`, module/CMake/dependency
    inventory, Lua 5.1 compatibility design, AOT game-loading design, and
    milestones L0-L4 starting from a minimal window game
    (`examples/love_native/main.lua`).  Host embedding (L0) is already
    demonstrated by `tests/host_test.c`.

## Evidence (commands and results)

Run on this machine (Linux x86-64, gcc 14, Lua 5.4.7 host):

- `lua5.4 compiler/interop/tests/run_interop_tests.lua` -> **17 passed, 0
  failed** (after the LuaNC G7+ merge and the SDK lifecycle changes): SDK
  example, API self-test, C++ module, authentic LuaFileSystem suite,
  authentic LPeg suite, host embedding with two independent states,
  declarative bindings, GC stress and the native package format (including
  corruption detection).
- LuaFileSystem's own suite prints `LuaFileSystem 1.9.0` ... `Ok!` and exits
  0; also under `-fsanitize=address,undefined` with `LUANC_GCSTRESS=50` and
  `500` (CI job `sanitizers` runs exactly that).
- The complete interop runner under `-fsanitize=address,undefined`
  (`ASAN_OPTIONS=detect_leaks=1`, `UBSAN_OPTIONS=halt_on_error=1`): **17
  passed, 0 failed** - every example, both authentic suites and the host
  embedding are sanitizer-clean.  CI now runs leak detection for every test
  executable (the LPeg run opts out only for the compiler subprocess it
  spawns) and proves the sanitizers catch a known-bad program.
- `lua5.4 compiler/tests/run_tests.lua` -> **93 passed, 0 failed** (no
  regression in the compiler).
- `lua5.4 compiler/tests/run_differential.lua` -> **24 passed, 0 failed** (no
  regression in the native runtime).
- `lua5.4 compiler/interop/tools/interop_audit.lua` -> **interop audit
  passed**: no Lua library in `ldd`, no undefined Lua symbols, no PUC VM or
  LuaJIT symbols, no bytecode signature, compiled functions in `objdump`,
  correct output from an empty environment.

## Runtime integration status

`INTEGRATION.md` is the contract.  The runtime extension is guarded by
`LNC_INTEROP`; the default compiler build is unchanged.  The runtime owner
has cherry-picked the GC fixes from this branch (`675f7ae`), and I3 merged
their branch, so the two runtimes have converged: the interop branch no
longer carries a private copy of the runtime fixes.

## Files

Interop (all under `compiler/interop/`): `README.md`, `DESIGN.md`,
`INTEGRATION.md`, `CAPI_MATRIX.md`, `DISTRIBUTION.md`, `PORTABILITY.md`,
`ROADMAP.md`, `LOVE_NATIVE.md`, `COMPAT_51.md`, `LUAMAKE_LOVE.md`,
`PACKAGING.md`, `BENCHMARKS.md`, `RUNTIME_GC_REPORT.md`, `HANDOFF.md`,
`include/`, `src/`, `tools/`, `tests/`, `examples/`, `love/`,
`benchmarks/`, `vendor/luafilesystem/`, `vendor/lpeg/`.

Shared files touched (all guarded/inert without an `interop` manifest):

- `compiler/src/luanc/backend/c/runtime/luanc_rt.h` and `luanc_rt.c`
  (`#ifdef LNC_INTEROP` blocks only).
- `compiler/src/luanc/backend/c/emit.lua` (optional include + call).
- `compiler/src/luanc/backend/c/build.lua` (interop objects and flags).
- `compiler/src/luanc/backend/c/init.lua` (route interop to separate
  compilation).
- `compiler/src/luanc/driver.lua` (manifest `interop` table, native modules
  in the require graph, artifact cache key).
- `.github/workflows/luanc-interop.yml` (new).

## Next actions (ordered)

1. Read the CI result of the I5 checkpoints and keep the matrix green.
2. LÖVE Native L4: gamepads need a device (no virtual joystick exists in
   CI); video, streaming audio, threads and channels are done.
3. LuaSec (or another communications library) in the ecosystem, recorded in
   `CAPI_MATRIX.md`; `FFI_STRATEGY.md` is the plan for LuaJIT-ffi projects.
4. The traceback handler ordering (the runtime runs the message handler after
   unwinding): the owner's call, since it is the error-machinery design.
5. `lua_KFunction` continuations with real resumption.
6. Shared native modules with ABI + runtime signature checks.
7. Ship the SDK in the compiler distribution (`tools/dist.lua`) once the
   runtime owner accepts the contract.
8. First functional LOVE Native distribution for Windows (then macOS,
   ARM64 and the Android APK prototype): the CI matrix must be green first,
   and each platform needs its engine cross-build, not just the SDK.

## Known limitations found by authentic modules

- LPeg's `re.lua` module exceeds the compiler's current register limit
  (`MAX_SLOTS`), so the LPeg suite is truncated before its `re` section;
  every assertion before that point is unmodified and passes.
- LPeg's suite runs in dynamic mode because one assertion compiles a chunk
  at run time; that path needs a native CLI as `LUANC_BIN` (the test runner
  builds one).
- The LPeg run opts out of LeakSanitizer only for the short-lived compiler
  CLI it spawns; memory errors are still checked, and every other test
  executable runs with leak detection on.

## Open questions for the runtime owner

- Accept the three new tags/GC type under `LNC_INTEROP`, or expose a generic
  "foreign GC object" hook instead?
- Should `lua_State` become per-coroutine before LÖVE, or can L1-L3 live
  with one API state per runtime state?
- Should the `FILE*` bridge stay in the SDK (documented) or should io
  handles become real userdata in the runtime?
