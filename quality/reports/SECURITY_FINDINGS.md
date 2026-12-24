# Security findings register (Quality Lab Security Lab)

Separate from the semantic findings register (`FINDINGS.md`). Each entry has
a stable `SEC-xxx` ID, affected component and exact revision where confirmed,
severity, security impact, trust boundary, defensive reproduction, remediation,
owner and verification status. **No exploit payloads are recorded.**

Evidence revisions: standalone compiler `007d5f4` (DYNABI 6, runtime
`a709aa68cb8224ec`, header `a92937fb809c3c75`); integration/Interop reference
`79b4cc0`/`eb797c0` (Q11 evidence preserved). Historical Q9/Q11 verdicts are
not modified by entries here.

Severity vocabulary:
- **Critical/High**: blocks security acceptance for the stated execution model.
- **Medium**: requires containment or explicit scope limitation.
- **Low**: hardening/defense-in-depth.
- **Informational**: architectural limitation/trust assumption to document.
Status: **CONFIRMED** (reproduced by source/executed defensive test),
**SUSPECTED/HARDENING** (source-review weakness, bounded impact), **DOCUMENTED**
(architectural limitation), **FIXED/VERIFIED** after independent re-test.

| ID | Severity | Component | Revision | Summary | Status |
| --- | --- | --- | --- | --- | --- |
| SEC-001 | Medium (High if untrusted scripts are accepted) | LuaNC Native Dynamic chunk cache / executable mappings `<br>`(Linux x86-64, `007d5f4`) | `007d5f4` | No automatic cache budget/eviction or per-chunk compile quota; unique runtime chunks grow cache files/storage linearly and live closures keep RX mappings alive. Bounded probe + official constructs workload quantify growth; manual cleanup works. | **CONFIRMED** — hardening/resource limitation; remediation requested |
| SEC-002 | Low (hardening) | LuaNC fastlib executable cache `<br>`(`$XDG_CACHE_HOME/luanc/fastlib`) | `007d5f4` | Fastlib `.so` is loaded by `dlopen` after ABI/runtime signature checks from a private 0700/owner-checked directory, but there is no full-content hash verification of the file before load; chunk cache has a content-hash sidecar. Same-user cache is trusted executable state; corruption/tampering can fail or execute code. | **CONFIRMED** source-review hardening item; permissions/hash-corruption tests for chunk cache pass; requested content verification |
| SEC-003 | Low (hardening) | LNCJIT1 native blob metadata parser `<br>`(`lnc_jit_install`, `luanc_rt.c`) | `007d5f4` | Header/metadata bounds checks include 32-bit arithmetic expressions before casting/comparison and do not validate alignment/overlaps of descriptor/function-table offsets; crafted cache blobs only reachable with same-user cache write/trusted emitter, but native-blob parser should be defensively hardened. | **CONFIRMED** source-review hardening item; no exploit test / not a blocking vulnerability |
| SEC-004 | Informational | Entire ecosystem (LuaNC, LuaMake, Studio, TermLib, LÖVE) | `007d5f4` / `eb797c0` | No sandbox or execution isolation: valid Lua/native code has full process/user OS capabilities (`os`, `io`, native modules, project build commands). Compiler memory safety ≠ application permissions ≠ isolation. Must not execute untrusted Lua/native code without external isolation/limits. | **DOCUMENTED** architectural limitation; separate criteria for Strict AOT vs Native Dynamic |
| SEC-005 | Low (hardening) | CI workflows (TermLib/integration) | `71bae5e` quality lab / `79b4cc0` integration | Static CI review found 4 workflow files without top-level `permissions:` (TermLib `.github/workflows/matrix.yml`; integration-tree `luanc-interop.yml`, `luanc.yml`, `matrix.yml`) and 6 distinct action references pinned by mutable tag rather than full commit SHA. No release/publish/merge-to-main workflow found; no secrets in audited workflows. | **CONFIRMED** static review; owner CI maintainers; remediation requested |
| SEC-006 | Informational | Interop SDK / native modules / executable caches | `eb797c0`/`79b4cc0` + `007d5f4` | ABI and runtime signature checks reject accidental mixing, and cache content hashes detect corruption/incomplete publication, but neither authenticates a malicious module/cache entry; native `.so` and trusted project/tool configuration are code with process privileges. | **DOCUMENTED** trust assumption (`THREAT_MODEL.md`); Q11 ASan/UBSan/install/audit evidence cited |
| SEC-007 | **High** (Native Dynamic security acceptance blocker) | LuaNC direct x86-64 JIT path (`lnc_call`, `luanc_rt.c:1499`) | `007d5f4` | Under clang ASan+UBSan `-O0`, direct JIT prints step1 then crashes with SEGV reading closure at `lnc_call:1499`; dynamic/cache/fuzz/JIT maps probes fail; candidate owner GCC ASan dynamic job fails (timeout). C fallback (`LUANC_JIT=0`) and unsanitized control complete the same minimal workload; JIT-path-specific. | **CONFIRMED open** — blocks Native Dynamic security acceptance; remediation requested |
| SEC-008 | **Medium** (confirmed close-path UAF) | LuaNC runtime `lnc_jit_closestate` (`luanc_rt.c:3738`) | `007d5f4` | `lnc_jit_closestate` frees kind-2/4/5 nodes (including `head`) then dereferences `head->kind` after the loop; any dynamic host closing with kind-5 dump nodes and no kind-6 JIT-index sentinel triggers ASan heap-use-after-free at state close. Fallback and cache-refusal hosts reproduce; fix is local capture/unlink. | **CONFIRMED open** — memory-safety UAF; remediation requested |

## SEC-001 — Unbounded Native Dynamic cache and executable-mapping resources

- **Affected component:** LuaNC Native Dynamic runtime/cache (`007d5f4`),
  `L-035`/`L-038` documented limitations.
- **Trust boundary:** application/runtime resource budget; not a same-user or
  remote privilege boundary by itself.
- **Security impact:** a workload (including semi-trusted or accidental
  scripts that call `load` with many unique chunks) can consume unbounded
  disk/inodes and memory mappings; independent Q12 run `51653597309` measured
  official `constructs.lua` creating **205,198 LNCJIT1 blobs** (plus 205,198
  `.hash` sidecars: 410,396 files, 602,958,481 bytes) within the 900 s budget.
  No built-in max cache
  size/file count/eviction or per-chunk compile quota; failure is delegated to
  OS limits/filesystem exhaustion.
- **Defensive reproduction:** `quality/security/resource_probe.lua --n=64`
  measures unique-chunk cache file/byte growth, file-descriptor boundedness,
  RX mapping growth/release after GC and retained closures; Q12
  `l038_probe.lua` measures official constructs under the original 900 s
  budget (elapsed, peak RSS, cache files/bytes, cleanup). Evidence/results:
  `../reports/SECURITY_ASSESSMENT_007d5f4.md`.
- **Recommended remediation (LuaNC owner):** optional configurable cache
  budget/eviction (`LUANC_DYNCACHE_MAX_BYTES`/max files/file-size cap),
  predictable error when exceeded, cleanup of `tmp-*`/prune helper, doc
  explicit per-chunk timeout/quota; keep OS `ulimit`/cgroup guidance.
- **Verification status:** CONFIRMED open; no fix at `007d5f4`.

## SEC-002 — Fastlib executable cache lacks full-content verification

- **Affected component:** LuaNC fastlib loader (`lnc_jit_get_compiler`,
  `lnc_jit_load_fastlib`, `lnc_jit_prepare_fastdir`), `007d5f4`.
- **Trust boundary:** persistent executable cache ↔ process; private directory
  (same uid, no group/world write) is assumed uncompromised for same-user.
- **Security impact:** corruption/replacement of `fast-<key>.so` in the user
  cache is not detected by a full-content checksum; `dlopen` checks ABI and
  runtime signature functions exported by the library, which an attacker
  controlling the cache can satisfy. Same-user already has code execution as
  that user, so severity is Low/hardening; defense-in-depth and crash
  robustness improve by verifying a content hash before load (as already done
  for chunk cache blobs). Fastlib caches from different compiler/runtime/source
  identities are keyed separately.
- **Defensive evidence:** source review; `jit_audit.lua` verifies owner/mode
  checks, world-writable/symlink refusal, insecure fastlib directory not used,
  and corrupt chunk cache rebuild; `security-audit` Q11/Q12 runs.
- **Recommended remediation (LuaNC owner):** write/validate a full-content
  hash sidecar for fastlib (or verify a cryptographic digest) before `dlopen`,
  reject/replace mismatched fastlib; retain owner/mode checks.
- **Verification status:** CONFIRMED hardening open; no claim of cross-user
  privilege escalation; cache-integrity tests pending re-verification after fix.

## SEC-003 — LNCJIT1 metadata parser hardening

- **Affected component:** `lnc_jit_install` in
  `compiler/src/luanc/backend/c/runtime/luanc_rt.c`, `007d5f4`.
- **Trust boundary:** executable native artifact parser; current blobs come
  from trusted in-process emitter/private chunk cache; crafted blob requires
  same-user cache write (or a future untrusted artifact source).
- **Security impact (hardening):** 32-bit arithmetic in some bounds
  expressions can wrap before comparison with `data_size`; descriptor/table
  offsets are not checked for alignment/overlap. Current runtime verifies
  full-content `.hash` for chunk cache entries and private directory ownership,
  and malformed/truncated cache entries are rejected/rebuilt in defensive
  probes; no exploit is demonstrated or recorded.
- **Recommended remediation (LuaNC owner):** use 64-bit overflow-safe checked
  arithmetic for every header offset/count (`entry_desc + 64`,
  `ftab_off + nfuncs*16`, source/fixup ranges), validate alignment and
  descriptor size fields, cap `nfixups`/function counts to reasonable bounds,
  and add parser unit tests for malformed header combinations.
- **Verification status:** CONFIRMED source-review hardening open; not a
  blocking vulnerability under the current private-cache trust model.

## SEC-004 — No sandbox / execution isolation

- **Affected component:** all execution models; specifically **Native Dynamic**
  at `007d5f4` and **Strict AOT** artifacts.
- **Impact/limitation:** valid Lua code can call `os.execute`, file/process
  I/O; native modules/project builds run native code. Strict AOT removes
  runtime code generation but does not restrict OS capabilities or make code
  safe to run without OS permissions. Resource limits/quota are not sandboxing.
- **Required documentation/acceptance condition:** report and docs state this
  explicitly (`THREAT_MODEL.md`); security acceptance applies only to a
  trusted-code model unless the operator adds external isolation (separate
  user/container/VM, seccomp, read-only FS, cgroups/rlimits).
- **Status:** DOCUMENTED architecture limitation (no code fix required; do not
  advertise arbitrary untrusted Lua execution as safe).

## SEC-005 — CI workflow permissions and action pinning

- **Affected component:** CI infrastructure (4 files lack top-level
  `permissions:`: TermLib `.github/workflows/matrix.yml` and
  integration-tree `quality/.work/interop/.github/workflows/{luanc-interop,luanc,matrix}.yml`;
  third-party actions use tag refs). Audited quality/integration trees at
  `71bae5e`/`79b4cc0` (`security-ecosystem.log`).
- **Impact:** supply-chain/least-privilege hardening; no release/publish/merge
  workflow or secret exposure observed in audited files. Mutable tags can be
  moved upstream; default token permissions depend on repository settings.
- **Defensive evidence:** `quality/security/ecosystem_audit.sh` source log in
  final Security audit run (`quality/reports/security-evidence/audit/security-ecosystem.log`,
  `pass=5 fail=0 info=13`).
- **Recommended remediation (CI maintainers):** add
  `permissions: contents: read` top-level to all workflows; pin third-party
  actions to full commit SHA (with Dependabot/review policy); keep release
  publication owner-gated.
- **Status:** CONFIRMED source-review hardening open.

## SEC-006 — Native module / executable-cache trust and authenticity

- **Affected component:** Interop SDK modules, `package.loadlib`/native
  extensions, fastlib/chunk caches, `LUANC_*`/`CC` environment configuration.
- **Impact/limitation:** `lnc_dynabi`/`lnc_dynruntime` and `.hash` checks
  prevent accidental incompatibility/corruption but are not signatures; an
  attacker who can place a native module in the search path or write a private
  cache can execute code as the process user. Internal package divergences
  (OOM, uninitialized calls) are memory-safety defects, separate from module
  authenticity.
- **Defensive evidence:** Q11 Interop ASan/UBSan/GC stress/install/audit
  (`reports/q11-evidence/`), static ecosystem/Interop audit, and cache
  permission/corruption probes in this round.
- **Recommended remediation (policy documentation):** state trusted native
  module/cache requirement in packaging/install docs; do not claim a security
  boundary from ABI signatures; use OS code-signing/immutable paths when
  authenticating third-party modules is required.
- **Status:** DOCUMENTED architectural/trust assumption; no code vulnerability
  claimed beyond the hardening items above.

## SEC-007 — Native Dynamic sanitizer memory-safety failure

- **Affected component:** LuaNC Native Dynamic direct x86-64 JIT/runtime
  (`compiler/src/luanc/backend/c/runtime/luanc_rt.c:1499`, `lnc_call`), at
  `007d5f4`. Strict AOT artifacts do not compile/use this direct JIT path;
  historical Strict AOT rejection is unchanged.
- **Trust boundary:** arbitrary Lua source/chunks loaded via `load`/JIT
  compiler in an application using Native Dynamic; memory-safety defects can
  corrupt the process (not a sandbox escape claim — see SEC-004).
- **Defensive reproduction (confirmed):**
  - Independent triage `quality/security/sanitizer_triage.lua` in final
    Security Lab run `51651530036` (`71bae5e`, job `159658514326`): direct
    sanitized JIT host prints `step1 1 1`, then ASan `SEGV` at
    `lnc_call` line 1499 (`#1 lnc_fn0 unit0.c:119`); external C fallback
    (`LUANC_JIT=0`) executes the same steps correctly and only hits
    `SEC-008` at close; unsanitized control exits 0 with identical stdout.
  - Clang ASan+UBSan `-O0` (`-fsanitize=address,undefined
    -fno-omit-frame-pointer -g -O0`, `ASAN_OPTIONS=detect_leaks=0`):
    `run_dynamic_tests.lua` fails `dynamic output` at line 1/2 with
    `AddressSanitizer: SEGV on unknown address ... READ`, stack
    `#0 lnc_call luanc_rt.c:1499:11` → `#1 lnc_fn0 gen.c` →
    `#2 lnc_call` → `#3 lnc_callmain` → `#4 main`; subsequent warm/cache/
    module-memory checks fail. `run_dynamic_cache_tests.lua` cold run and
    dependent checks crash with signal 6; sanitized fuzz seed LNCBIN1 and
    cache metadata mutations crash; `jit_audit.lua` maps probe crashes at the
    same site.
  - Final Security Lab run `51651530036` (lab `71bae5e`) re-confirmed:
    sanitized fuzz 9/11 (seed LNCBIN1 and corrupt-hash crash), sanitized
    dynamic 1/5, sanitized cache failures, sanitized JIT audit 12/27 with
    maps-probe SEGV; audit job (unsanitized) success.
  - Candidate owner CI: `luanc` run `51641267746`, job `ASan + UBSan
    differential` `159624278643` failed on `run_dynamic_tests.lua` under GCC
    ASan/UBSan (dynamic output timeout 300 s; cold/warm timeouts; corrupt
    cache no cached module); `matrix` run `51641267765` also failed Lua 5.5
    LuaMake soak (`orphan processes`). Candidate is not a green checkpoint.
- **Security impact:** blocking for Native Dynamic security acceptance until
  root cause is fixed and independently re-tested under sanitizers. Normal
  unsanitized Q12 semantic/differential/dynamic/cache tests pass; no exploit
  is claimed and no exploit payload is recorded. Fallback sanitized output
  passes until the independent SEC-008 close UAF, so SEC-007 is isolated to
  the direct JIT path.
- **Recommended remediation (LuaNC owner):** reproduce at `007d5f4` with the
  sanitizer commands above; identify whether the defect is JIT/runtime
  memory lifetime/GC rooting, JIT ABI/machine-stack interaction with
  sanitizer-instrumented helpers, or another UB in the direct path; add a
  focused ASan/UBSan regression for JIT-created closure load/call; re-run gcc
  and clang sanitized dynamic/cache/fuzz/JIT suites and dynamic tests under
  both sanitizer compilers. Do not weaken or skip the sanitizer tests.
- **Verification status:** CONFIRMED open at `007d5f4`; exact triage and
  final Security Lab run evidence in
  `../reports/SECURITY_ASSESSMENT_007d5f4.md`.

## SEC-008 — `lnc_jit_closestate` heap-use-after-free on dynamic state close

- **Affected component:** `compiler/src/luanc/backend/c/runtime/luanc_rt.c`
  `lnc_jit_closestate` (lines 3711–3744 at `007d5f4`).
- **Root cause (source-confirmed):** the function saves
  `lnc_dynmod *head = (lnc_dynmod *)S->dynmods;` then loops over
  `S->dynmods`, freeing kind-2/4/5 nodes including `head` when it is not a
  kind-6 JIT-index sentinel (for example kind-5 dump nodes emitted by a
  dynamic host). After the loop it executes
  `if (head && head->kind == 6)`, dereferencing freed `head`.
- **Defensive reproduction:** final Security Lab run `51651530036` (lab
  `71bae5e`, job `159658514326`, artifact `security-sanitizers-51651530036`)
  shows under clang ASan+UBSan `-O0`: fallback-sanitized triage host
  completes stdout `step1..step4` then exits 134 with
  `AddressSanitizer: heap-use-after-free` at `lnc_jit_closestate:3738:21`,
  freed at `:3732:7`, allocated via `lnc_dump_node_add:3109` /
  `lnc_register_dump:3124`; the perm-sanitized cache-refusal host has the
  same UAF after correct `load true true` output; sanitized `jit_audit`
  cache-refusal probes fail the same way. Strict hosts do not compile this
  dynamic-only close path.
- **Security impact:** confirmed memory-safety UB in a state-close API; in
  non-ASan builds the freed-byte read is usually benign but still UB, and if
  the freed node is reallocated with `kind == 6` the branch would read
  `head->next` and double-free `head`. Severity Medium; no exploit is
  claimed. Fix is small and independent of SEC-007.
- **Recommended remediation (LuaNC owner):** capture `head_is_index` (or
  `head_kind`) before the loop, or handle/remove the index sentinel explicitly
  before freeing nodes; never dereference `head` after freeing it; add an
  ASan/UBSan regression for a dynamic host that calls `lnc_closestate` with
  only kind-5 modules (and for mixed 5/6/2 lists). Also free kind-1 fastlib
  nodes on close if ownership permits (observation, not the UAF itself).
- **Verification status:** CONFIRMED open at `007d5f4`; stack/raw log in
  final Security Lab artifact and `SECURITY_ASSESSMENT_007d5f4.md`.

## Remediation request tracking

Actionable requests were also placed in
`../reports/SECURITY_REMEDIATION_REQUEST.md` for the compiler owner. Findings
are closed only after source change and independent re-execution at a new
pinned revision.
