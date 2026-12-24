# Independent JIT security review — LuaNC direct x86-64 backend

Candidate: `feat/lua-native-compiler` `007d5f4eba1b0d510a12458a1b365374541eb3b0`
(DYNABI `luanc-dynamic-6`; runtime `a709aa68cb8224ec`; header
`a92937fb809c3c75`). Reviewer: Quality Lab Security Lab, independent of the
implementation work. Historical Q9/Q11 verdicts are untouched.

## Reviewed source

- `compiler/src/luanc/backend/x64/{init,asm,emit,fastlib,undump}.lua`
- `compiler/src/luanc/backend/c/runtime/luanc_rt.c` / `luanc_rt.h`
- `compiler/src/luanc/backend/c/emit.lua`, `compiler/tests/run_dynamic_tests.lua`,
  `compiler/tests/run_dynamic_cache_tests.lua`, `compiler/tests/dynamic/host.lua`
- `compiler/docs/{limitations,decisions,EXTENSIONS,contracts}.md`

## Findings by security property

### 1. Write XOR Execute and executable mapping policy

Reviewed path in `luanc_rt.c`:

1. `lnc_jit_install()` validates the LNCJIT1 header and sizes, then allocates
   anonymous memory with `mmap(NULL, maplen, PROT_READ | PROT_WRITE,
   MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)`.
2. Code and data are copied; helper function pointers and absolute fixups are
   written while the mapping is writable. It never requests `PROT_EXEC` in
   the `mmap` call.
3. `mprotect(mem, maplen, PROT_READ | PROT_EXEC)` is applied only after all
   writes. If `mprotect` fails, the mapping is unmapped and an error returned.
4. No runtime source requests `PROT_WRITE | PROT_EXEC` or `rwxp`. The
   executable verifier `quality/security/jit_audit.lua` checks these source
   invariants and reads `/proc/self/maps` before, during and after execution
   to assert no `rwx` mapping appears and anonymous `r-xp` mappings appear
   while closures live.
5. Generated functions are called through the mapped code address; runtime
   helpers are called through the 64-entry helper pointer table in data.
   On x86-64 instruction and data caches are coherent, so no explicit icache
   flush is required. **No AArch64 direct backend exists at this pin**; a
   future AArch64 backend must implement W^X and explicit instruction-cache
   synchronization and receives a fresh audit.

**Assessment:** the executable-memory policy is W^X in source and in the
mapped process (`SEC-001` not a W^X finding). This does not make the mapping
or the process a sandbox.

### 2. Executable mapping lifetime, ownership and GC interaction

- A JIT program is owned by `lnc_dynmod` (`kind == 2`) and indexed by content
  key and by function code address (`lnc_jitfn` hash entries). The program
  counts live entry closures (`jit_closures`); `lnc_jit_release_luafn()` is
  called when a closure is swept, decrements the count and calls
  `lnc_jit_unlink_free()` at zero: index/function entries are removed,
  `munmap(prog->jit_mem, prog->jit_mapsize)` releases the code, and the
  program node is freed.
- `lnc_jit_closestate()` walks per-state dynamic modules and unmaps JIT
  programs on state close. Per-state indexes/helper data are freed.
- A closure reaching code that is unmapped would be a use-after-free; the
  lifecycle probes (`direct_backend.lua`, `jit_audit.lua`,
  `resource_probe.lua`) check that dropping the last closure and forcing GC
  removes the anonymous `r-xp` mapping, while retaining closures keeps it.
  Sanitizer runs exercise closure release under GC stress and state close.
- `lnc_jit_load_blob()` reuses an installed program when the same key is
  already present; duplicate content is not mapped twice.

**Assessment:** design has an explicit owner/count/unmap path for normal
JIT programs, but the Q12 sanitizer run found a close-path UAF in
`lnc_jit_closestate` (`SEC-008`): it caches `head = S->dynmods`, frees
kind-5/4/2 nodes including `head` when no kind-6 index exists, then reads
`head->kind` after the loop. This is confirmed by ASan in fallback and
cache-refusal hosts and must be fixed before Dynamic closure/state-close
security acceptance. Exact evidence is in the revision assessment.

### 3. Calling convention, stack alignment, register preservation

- Generated functions follow System V AMD64: parameters in
  `rdi, rsi, rdx, rcx, r8, r9`; first `push rbp`, `mov rbp, rsp`, then
  `sub rsp, frame_size` where `frame_size = ceil(used/16)*16`. At entry the
  return address makes `rsp` misaligned by 8; `push rbp` plus a 16-byte
  multiple keeps the call-site ABI alignment (16-byte) for helper `call`
  instructions.
- The generated code saves `rbp`; callee-saved register use is limited to
  stack/frame addressing and values are reloaded from the frame across
  runtime-helper calls. The helper functions are compiled by the host C
  compiler with the same runtime header.
- The 64 helper indices in `x64/emit.lua` and `lnc_jit_helpers[]` in
  `luanc_rt.c` are matched (helper index table `H`); semantic/differential
  tests exercise arithmetic, calls, varargs, tables, patterns, errors,
  coroutines and GC paths through the helpers.
- **Residual risk / Q12 executed evidence:** static read says the register
  usage/prologue stack math follows the SysV shape, but the Q12 sanitizer
  profile at `007d5f4` produced a real ASan/UBSan failure at `lnc_call`
  when invoking a JIT-created closure (`SEC-007`). That failure is blocking
  and must be fixed/understood rather than dismissed from static review;
  details and direct-vs-fallback triage are in
  `../reports/SECURITY_FINDINGS.md` and
  `../reports/SECURITY_ASSESSMENT_007d5f4.md`. No exploit is claimed.

### 4. LNCJIT1 parser / bounds validation and memory ownership

`lnc_jit_install()` checks magic `LNCJIT1\0`, version 1, helper count,
`code_size & 7`, `data_size >= helper_count*8`, `entry_mode <= 1`,
entry code/descriptor bounds, function-table bounds, source bounds, total
length and fixup-table length. Each fixup checks `off + 8 <= data_size` and
its kind; unknown kinds/unmappable metadata return an error and unmap.

**Hardening items identified (see `SEC-003`):**

- Some bounds expressions use 32-bit operands before validation (for example
  `entry_desc + 64` and `ftab_off + nfuncs * 16`); an overflow-safe 64-bit
  check should be used for every offset/count before addition.
- The parser does not validate alignment of descriptor/function-table
  offsets or reject overlapping/out-of-order metadata tables; it trusts that
  emitted blobs were produced by the internal emitter.
- The helper pointer table and absolute fixups are data-driven; only a
  trusted emitter/cache should produce blobs. Crafted cache blobs are not
  reachable through untrusted Lua source alone (the runtime compiles source
  via fastlib/IR and writes its own LNCJIT1 blob).

**Reachability/trust:** chunk cache blobs live in a user-private directory
(`0700`, owner check) and are trusted only after a full content hash matches
the `.hash` sidecar. A same-user attacker who can write that directory can
already execute code as that user; the content hash defends against
corruption/incomplete/foreign writes, not a malicious same-user writer.
Still, this is a native-artifact parser and should be hardened defensively.

### 5. Fastlib loading and environment trust

- `lnc_jit_get_compiler()` resolves `LUANC_FASTLIB` or builds/loads
  `$XDG_CACHE_HOME/luanc/fastlib/fast-<key>.so`; `lnc_jit_prepare_fastdir()`
  enforces `lnc_cache_private()` (directory, owner, not group/world writable)
  and creates `0700` directories.
- On load it checks `lnc_dynabi()` equals `LNC_DYNABI` and
  `lnc_dynruntime()` equals the host `LNC_RUNTIME_SIG`; it does not perform a
  full content hash/Authenticode-style verification of the fastlib file.
  This is a same-user trusted executable cache assumption (`SEC-002`).
- `LUANC_BIN`, `LUANC_RUNTIME_DIR`, `LUANC_SRC`, `LUANC_CFLAGS`, `CC`,
  `LUANC_FASTLIB` are trusted configuration. `lnc_jit_build_fastlib()` builds
  a shell command with the configured compiler; it quotes source/output/error
  paths but treats the compiler command as trusted. Applications must not let
  untrusted input set these environment values (`SEC-006` trust boundary).

### 6. Architecture/ABI validation and fallback

- `DYNABI` stayed `luanc-dynamic-6`; `LNC_RUNTIME_SIG` changed to
  `a709aa68cb8224ec` and the header signature to `a92937fb809c3c75`. Dynamic
  modules and fastlib caches are invalidated by runtime signature identity;
  Q12 ABI check validates both signatures and that the candidate differs from
  the Q11 integrated and previous G12.6 signatures.
- `LUANC_JIT=0` forces the external C-toolchain fallback path (ELF shared
  module) on Linux x86-64; otherwise the direct LNCJIT1 path is used. The
  independent direct-backend probe checks both paths produce identical
  outputs and that cold direct vs fallback differ in cache format and
  compiler invocation count.
- On non-x86-64 targets the direct path is not compiled/used; the C-toolchain
  fallback retains the older cost model (`L-038`). This audit does not claim
  AArch64 JIT validation.

## Defensive verification infrastructure

- `quality/security/jit_audit.lua`: source W^X/cache-check inspection,
  `/proc/self/maps` before/after/GC, no-RWX assertion, world-writable/symlink
  cache refusal, insecure fastlib-dir refusal, corrupt cache rebuild, strict
  artifact independence.
- `quality/compiler/direct_backend.lua`: independent semantic differential,
  direct-vs-C-fallback comparison, strace warm-run no-child-exec and RX
  `mprotect`, LNCJIT1 cache format, stale/corrupt/flag/identity invalidation,
  strict boundaries, separate-unit link/run. The two-state
  `lnc_aot_pool`/`lnc_aot_run` API is an integration `79b4cc0` feature and is
  not claimed by standalone `007d5f4` evidence.
- `quality/security/fuzz_binary.lua`: deterministic malformed source, PUC
  and LNCBIN1 mutations and cache metadata mutations with failing-case
  preservation.
- `quality/security/resource_probe.lua`: bounded cache/files/FD/mapping growth,
  retained mappings, catchable stack overflow, cleanup.
- `quality/security/sanitizer_triage.lua`: runs a minimal load/closure/call
  probe compiled with the job's sanitizer flags (direct JIT), with
  `LUANC_JIT=0` (external C fallback), and with an unsanitized control on the
  same runner; preserves stdout/stderr for each condition.
- Sanitizer job: ASan+UBSan with `-O0` on bounded fuzz, dynamic tests, cache
  tests, JIT audit and the direct-vs-fallback triage probe.

Exact execution results, revision pins and run IDs are in
`../reports/SECURITY_ASSESSMENT_007d5f4.md` and the Security Lab run
artifacts.
