# Security remediation requests — LuaNC / ecosystem owners

From: Quality Lab Security Lab. Last revision: 2026-12-24 (Q13 at compiler
`b9ef892`, product-engineering `133a110`, integration `79b4cc0`). This file
is a defensive, actionable request; no exploit payloads are included. The
cycle is documented in `../security/REMEDIATION_WORKFLOW.md` and blocking
criteria in `../security/RELEASE_BLOCKING_CRITERIA.md`.

## Q13 verification update (compiler `b9ef892`, Security run `51671982172`)

- **SEC-007 — FIXED/VERIFIED.** The `no_sanitize("function")` wrapper around
  `lnc_call_lua` removes the direct-JIT sanitizer crash: clang and gcc
  ASan+UBSan at `-O0` both complete the direct-JIT triage, sanitized dynamic
  tests (7/7) and sanitized x86-64 JIT harness (4/4) with exact expected
  output and no sanitizer diagnostic. Keep the regression and the documented
  scope note (internal fastlib build strips `LUANC_CFLAGS`).
- **SEC-008 — STILL OPEN (blocking).** Under both clang and gcc ASan+UBSan,
  `lnc_jit_closestate` still reports `heap-use-after-free` at
  `compiler/src/luanc/backend/c/runtime/luanc_rt.c:3779:21` (freed at
  `:3773:7`) on cache-refusal / close-with-kind-5 hosts. Fix the
  `head->kind` dereference after the free loop and add a sanitized
  regression; then rerun the Q13 security sanitizer gate.
- **SEC-001 — partially mitigated.** Default chunk-cache admission now bounds
  allocated cache-file bytes to 16 MiB (`LUANC_DYNCACHE_BUDGET`, `0` =
  memory-only); official `constructs.lua` stayed within the 900 s budget with
  2,041 LNCJIT1 blobs/4,082 files. There is still no per-chunk compile quota
  and retained closures keep RX mappings until GC; document remaining limits.
- **SEC-002 — OPEN (low hardening).** Fastlib `.so` still `dlopen`s without
  a full-content hash; add sidecar/content verification before `dlopen`.
- **SEC-003 — PARTIAL.** LNCJIT1 v3 checks now use 64-bit
  descriptor/table/source and fixup bounds; alignment/overlap/count caps remain
  to harden and test.
- **SEC-009–SEC-013 — product-engineering hardening findings (low; see
  register).** Manifest symlink traversal in Lua/native uninstall and native
  stage/rollback cleanup; trailing-slash and embedded-NUL C manifest parsing.
  Prefix ownership is the documented trust boundary, but these should be
  confined to the prefix as defense-in-depth.
- **SEC-005 — OPEN (low).** Compiler/product/integration workflows still lack
  top-level `permissions:` (`luanc.yml`, `matrix.yml`, `luanc-interop.yml`)
  and use six action@tag references. Set least privilege and pin actions.
- **QA-003/QA-035/QA-036:** Q13 repeats the deterministic stress; QA-036
  `calls.lua` dynamic remains a timeout under GC stress while the official
  `calls/locals/gc` dynamic subset passes (XPASS) in the normal adapter.
  Do not close intermittent findings from a clean run.

## Q12 historical requests (compiler `007d5f4`)

## To the LuaNC compiler owner (`feat/lua-native-compiler` `007d5f4`)

1. **SEC-001 (Medium / resource containment):** Add configurable bounds and
   predictable failure for the Native Dynamic chunk cache and runtime
   compilation path (for example maximum cache bytes/files, maximum chunk
   size, eviction/prune entry point, cleanup of abandoned `tmp-*`), and
   document required OS-level quotas/cleanup for applications that accept
   semi-trusted scripts. Keep the 900-second official constructs budget and
   current cache identity; no acceptance test may hide the cost.
2. **SEC-002 (Low / executable cache integrity):** Add full-content hash
   verification for the fastlib cache (`fast-<key>.so`) before `dlopen`, or
   equivalent integrity validation, matching the chunk-cache sidecar model;
   retain owner/mode checks and reject/replace mismatches safely.
3. **SEC-003 (Low / native parser hardening):** Replace 32-bit bounds
   additions in `lnc_jit_install` with overflow-safe 64-bit checks, validate
   alignment/size/overlap of descriptor/function-table/fixup ranges and cap
   unreasonable counts; add malformed LNCJIT1 regression cases.
4. **SEC-007 (High / Native Dynamic blocker):** Fix the direct-JIT sanitizer
   failure (`lnc_call`, `luanc_rt.c:1499`) reproduced by
   `quality/security/sanitizer_triage.lua`: direct JIT prints `step1 1 1`
   then ASan `SEGV`; C fallback and unsanitized control complete the same
   workload. Verify under both gcc and clang ASan+UBSan at `-O0` with the
   dynamic/cache/fuzz/JIT suites and triage. Do not disable or skip
   sanitizer checks; report root cause and regression test.
5. **SEC-008 (Medium / close-path UAF):** In `lnc_jit_closestate`, stop
   dereferencing `head` after freeing nodes (capture `head_is_index` before
   the loop or unlink the kind-6 sentinel explicitly) and add an ASan/UBSan
   regression for a dynamic host that closes with only kind-5 modules and no
   kind-6 index. Preserve the existing W^X/unmap behavior for kind-2 nodes.
6. **QA-003/QA-035/QA-036:** QA-003 stress probes and official coroutine/calls
   repetitions are run independently in Q12; keep the deterministic
   reproducers and GC-stress coverage. A clean campaign is not closure for
   intermittent findings.

## To Interop / ecosystem owners

7. **SEC-005 (Low / CI supply chain):** Set top-level
   `permissions: contents: read` on `matrix.yml`, `luanc.yml` and
   `luanc-interop.yml`; pin third-party actions to full commit SHAs where
   practical; keep release publication owner-authorized.
8. **SEC-006 (documentation):** State that ABI/runtime signatures are
   compatibility checks, not authenticity/isolation; native modules and
   project build commands execute with user privileges. Do not describe
   native extensions or LÖVE Native as sandboxed.

## Re-verification expected

After a fix is published at a new commit, Quality Lab will pin that exact
revision and re-run `quality/security/jit_audit.lua`,
`quality/compiler/direct_backend.lua`, `quality/security/resource_probe.lua`,
`quality/security/fuzz_binary.lua` and the sanitizer profile; only then will
the corresponding entry be marked FIXED/VERIFIED.
