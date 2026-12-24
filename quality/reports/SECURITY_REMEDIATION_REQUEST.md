# Security remediation requests — LuaNC / ecosystem owners

From: Quality Lab Security Lab. Date: 2026-12-24. This file is a defensive,
actionable request; no exploit payloads are included.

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
