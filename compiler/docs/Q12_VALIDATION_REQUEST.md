# Q12 focused validation request — LuaNC Native Dynamic

**Revision:** branch `feat/lua-native-compiler`, implementation commit
`b9ef892` (plus documentation and CI follow-up commits).  Baseline checkpoint:
`007d5f4` (pushed, CI run `51641267746`).  **Status:** request only; no
independent verdict is claimed here.  Historical Q9/Q10/Q11 reports and
verdicts are preserved unchanged; this request asks for a focused Q12
revalidation of the new revision.

## Scope

1. **Official Lua 5.4.9 suite, dynamic mode, in-process JIT**:
   - `constructs.lua` with a 900 s budget, fresh private cache, and a
     bounded `LUANC_DYNCACHE_BUDGET` (default 16 MiB); record wall time,
     peak disk/file count and peak RSS; verify exit 0 and `OK`.
   - `calls.lua`, `locals.lua`, `gc.lua` (oracle adapter, timeout 900).
   - `errors.lua`: verify exit 0 and all assertions; confirm the only
     stdout difference is the known implementation-defined L-033
     recursion-depth count line (4,654 native vs 999,962 PUC); do not
     alter the oracle to hide it.
2. **Direct native backends**:
   - x86-64 direct execution and AArch64 direct execution under QEMU via
     `compiler/tests/run_jit_backend_tests.lua` (23 programs, malformed
     blobs, multi-state isolation, GC/reopen lifecycle).
   - Verify direct x86-64/AArch64 coverage separately from the
     C-toolchain fallback; AArch64 cross/QEMU/Bionic emulation is not
     native ARM64 hardware or full Android application execution.
3. **Binary chunks**:
   - `run_dynamic_tests.lua` binary fixture comparison against PUC 5.4
     stdout (constants, nested closures/upvalues, env replacement,
     varargs, tables, stripped/plain metadata including
     `lastlinedefined`, errors, modes, binary readers, malformed inputs,
     self `string.dump` round-trips).  Also verify a run-time `load`
     chunk with a leading `#` is rejected (not a shebang) while `loadfile`
     still skips one.
   - Confirm supported formats are exactly `LNCBIN1` and stock PUC 5.4
     little-endian 8-byte integer/number bytecode; other PUC versions and
     LuaJIT bytecode are rejected safely.
4. **Cache and executable memory**:
   - Persistent cache budget/pruning (`LUANC_DYNCACHE_BUDGET`, including
     `0` memory-only and tiny-budget cases), corruption/checksum rejection,
     interrupted/concurrent publication and runtime/ABI mismatch
     rejection (`run_dynamic_cache_tests.lua`).
   - Executable-memory lifecycle: closure credit fix, GC reopen race,
     malformed `LNCJIT1` rejection, W^X mapping, AArch64 instruction-cache
     sync, and pending/temporary file cleanup.
5. **Sanitizers and GC stress**:
   - Clang ASan+UBSan: differential corpus, `run_dynamic_tests.lua`,
     `run_jit_backend_tests.lua`, and GC-stressed differential
     (`LUANC_GCSTRESS=1` / `200`).
   - Note: the internal fastlib multi-unit build strips `LUANC_CFLAGS` so
     CI budgets are met; the host runtime, helpers and JIT infrastructure
     remain sanitized, and the UBSan indirect-call function-type check is
     disabled only for the JIT entry call (`no_sanitize("function")`).
6. **Resource evidence**:
   - Constructs peak disk/file count/RSS, cache reduction vs ~1.6 GB on
     the previous checkpoint, soft-profile compilation latency, and the
     `benchmarks/jit.lua` comparison (PUC, LuaJIT, C-backend AOT,
     C-toolchain dynamic fallback, direct JIT).
7. **Existing AOT boundaries and suites**:
   - `run_tests.lua` (98/98 on this branch; note the 100 count belongs to
     integration branch commit `6aac559`, two integration-only
     `test_project.lua` alias tests, not lost coverage here),
     `run_differential.lua`, `run_project_tests.lua`,
     `run_dist_tests.lua`, strict `aot_audit.lua`.
8. **ABI / integration**:
   - `DYNABI` remains `luanc-dynamic-6` (public layouts/tags unchanged;
     additive `lnc_jit_fn_lastline`); runtime signature changed; all
     dynamic modules/fastlibs/caches must be rebuilt. `LNCJIT1` v3
     72-byte descriptors with `lastlinedefined`; x86-64/AArch64 cache
     identities separate. Verify rejection of mismatched modules/caches
     and confirm integration modules were rebuilt.

## Explicitly out of scope / not claimed

- No merge to `main` or the shared integration branch; no release.
- No full AArch64 fastlib/dlopen dynamic-loading validation on physical
  ARM64 or Android devices; no Apple MAP_JIT/entitlement bypass; no
  Windows JIT validation.
- L-023 real incremental/generational GC, L-033 iterative call stack,
  and full L-011 C-stack temporary emulation are documented residual
  limits, not claimed fixed.
- Historical Q9/Q11 verdicts are preserved; this request does not
  manufacture acceptance.

## Suggested environment

Run on owner CI (Linux x86-64, GCC/Clang, Lua 5.4.9; QEMU AArch64/NDK
static harness) and the independent Quality Lab revision setup.  Use a
fresh private cache per campaign; preserve raw logs and reports.
