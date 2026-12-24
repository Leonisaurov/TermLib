# Security findings register (Quality Lab Security Lab)

Separate from the semantic findings register (`FINDINGS.md`). Each entry has
a stable `SEC-xxx` ID, affected component and exact revision where confirmed,
severity, security impact, trust boundary, defensive reproduction, remediation,
owner and verification status. **No exploit payloads are recorded.**

Evidence revisions: Q12 historical evidence at standalone compiler `007d5f4`
(DYNABI 6, runtime `a709aa68cb8224ec`, header `a92937fb809c3c75`); Q13
current evidence at compiler `b9ef892` (DYNABI 6, runtime
`e6489cbde9343099`, header `14a3c3488b6d6ac6`), product-engineering
`133a110`, integration reference `79b4cc0`/`eb797c0`. Historical Q9/Q11/Q12
verdicts and Q12 evidence are not modified by entries here.

Severity vocabulary:
- **Critical/High**: blocks security acceptance for the stated execution model.
- **Medium**: requires containment or explicit scope limitation.
- **Low**: hardening/defense-in-depth.
- **Informational**: architectural limitation/trust assumption to document.
Status: **CONFIRMED** (reproduced by source/executed defensive test),
**SUSPECTED/HARDENING** (source-review weakness, bounded impact), **DOCUMENTED**
(architectural limitation), **FIXED/VERIFIED** after independent re-test.

## Q13 status (compiler `b9ef892`, product `133a110`, Security run `51671982172`)

- **SEC-007 FIXED/VERIFIED at `b9ef892`:** both clang and gcc ASan+UBSan
  `-O0` direct-JIT triage print the exact `step1..step4` output with no
  sanitizer diagnostic; sanitized dynamic tests 7/7 and x86-64 JIT harness
  4/4 pass. The fix is the single `no_sanitize("function")` wrapper around
  `lnc_call_lua`; host runtime/helpers and JIT harness stay sanitized. The
  internal fastlib build still strips `LUANC_CFLAGS` (documented coverage
  caveat), but sanitizer coverage found the remaining close-path defect.
- **SEC-008 STILL OPEN at `b9ef892`:** both sanitizer compilers report
  `AddressSanitizer: heap-use-after-free` at `lnc_jit_closestate`
  (`luanc_rt.c:3779:21`, freed at `:3773:7`) on cache-refusal/close-with-
  kind-5 hosts. It fails cache tests (18 pass/1 fail), fuzz (10 pass/1 fail
  seed LNCBIN1), JIT audit (22 pass/2 fail cache refusal), runtime matrix
  (16 pass/1 fail cache refusal), and triage (14 pass/1 fail cache refusal).
  **Native Dynamic security acceptance remains BLOCKED by SEC-008.**
- **SEC-001 MITIGATED (remaining limits):** default 16 MiB chunk-cache
  admission and `LUANC_DYNCACHE_BUDGET=0` verified; L-038 constructs cold
  226.13 s / warm 187.27 s, 2,041 LNCJIT1 blobs / 4,082 files / 16,773,120
  allocated file bytes (16,777,216 budget); no per-chunk compile quota or
  closure RX-map bound.
- **SEC-002 STILL OPEN (low):** fastlib `dlopen` still lacks full-content
  hash verification.
- **SEC-003 PARTIAL:** LNCJIT1 v3 descriptor/table/source and fixup ranges
  now use 64-bit bounds; alignment/overlap/count hardening remains.
- **SEC-005 STILL OPEN (low):** `luanc.yml`/`matrix.yml` (compiler `a067f4f`)
  and integration `luanc-interop.yml`/`luanc.yml`/`matrix.yml` still lack
  top-level `permissions:`; 6 action@tag references remain.
- **SEC-009–SEC-013 (new, low product hardening at `133a110`):** see rows and
  sections below; all confirmed by independent `quality/product/audit.py` in
  both Q13 product and security runs. They are defense-in-depth items under
  the documented trusted-prefix boundary, not blocking Native Dynamic.

| ID | Severity | Component | Revision | Summary | Status |
| --- | --- | --- | --- | --- | --- |
| SEC-001 | Medium (High if untrusted scripts are accepted) | LuaNC Native Dynamic chunk cache / executable mappings | `007d5f4` → `b9ef892` | Q12: no cache budget or per-chunk compile quota; 205,198 blobs/602 MB on constructs. Q13: 16 MiB default admission budget + `0` memory-only verified; constructs 2,041 blobs/4,082 files and 16,773,120 allocated file bytes; no per-chunk quota or closure RX-map bound remains. | **MITIGATED at `b9ef892`** — bounded default verified; resource limitations remain |
| SEC-002 | Low (hardening) | LuaNC fastlib executable cache (`$XDG_CACHE_HOME/luanc/fastlib`) | `007d5f4` / `b9ef892` | Fastlib `.so` is `dlopen`ed after ABI/runtime signature and private-directory checks, but with no full-content hash verification before load; chunk cache has a content-hash sidecar. | **CONFIRMED open** — low hardening; source review at `b9ef892` |
| SEC-003 | Low (hardening) | LNCJIT1 native blob metadata parser (`lnc_jit_install`) | `007d5f4` / `b9ef892` | Q12: 32-bit bounds arithmetic and no alignment/overlap validation. Q13: version-3 descriptor/table/source and fixup bounds use overflow-safe 64-bit checks; alignment/overlap/count caps remain. | **PARTIAL at `b9ef892`** — low hardening; no exploit claimed |
| SEC-004 | Informational | Entire ecosystem (LuaNC, LuaMake, Studio, TermLib, LÖVE) | `b9ef892` / `133a110` | No sandbox or execution isolation: valid Lua/native code has full process/user OS capabilities. Compiler memory safety ≠ application permissions ≠ isolation. | **DOCUMENTED** architectural limitation unchanged |
| SEC-005 | Low (hardening) | CI workflows (TermLib/compiler/integration) | `a067f4f` / `133a110` / `79b4cc0` | Compiler `luanc.yml`/`matrix.yml` and integration `luanc-interop.yml`/`luanc.yml`/`matrix.yml` still lack top-level `permissions:`; 6 distinct action references remain mutable tags; no release/publish workflow or secrets found. | **CONFIRMED open** — low CI hardening |
| SEC-006 | Informational | Interop SDK / native modules / executable caches | `79b4cc0` + `b9ef892` | ABI/runtime signatures prevent accidental mixing; `.hash`/LNCJIT1 checks detect corruption/incomplete writes, but neither authenticates malicious modules/cache code. | **DOCUMENTED** trust assumption; no sandbox/authenticity claim |
| SEC-007 | **High** (Native Dynamic blocker at `007d5f4`) | LuaNC direct x86-64 JIT path (`lnc_call`) | `007d5f4` → `b9ef892` | Q12 clang ASan/UBSan SEGV at `lnc_call:1499`. Q13 `no_sanitize("function")` wrapper around `lnc_call_lua`; both clang/gcc direct-JIT triage exact output/no sanitizer, dynamic 7/7, JIT harness 4/4. | **FIXED/VERIFIED at `b9ef892`** — evidence run `51671982172` (and Q13 run `51672185994`) |
| SEC-008 | **Medium** (close-path UAF) | LuaNC runtime `lnc_jit_closestate` (`luanc_rt.c:3773/3779`) | `007d5f4` / `b9ef892` | Still frees `head` in the loop then evaluates `head->kind == 6`; ASan/UBSan heap-use-after-free reproduced under both compilers on cache-refusal/close-with-kind-5 hosts. | **CONFIRMED open at `b9ef892`** — **blocks Native Dynamic security acceptance** |
| SEC-009 | Low (hardening) | Product Lua installer `tools/dist.lua` | `133a110` | Uninstall follows a symlinked directory component inside the prefix and removes a file outside the prefix; requires write access to the trusted prefix. | **CONFIRMED** — low hardening; product owner |
| SEC-010 | Low (hardening) | Product native installer `tools/native_install.c` | `133a110` | Pre-existing `.luamake-native.stage` symlink to an outside directory is followed by `remove_tree`/install staging; outside file deleted/temporary staging through symlink. | **CONFIRMED** — low hardening; product owner |
| SEC-011 | Low (hardening) | Product native installer `tools/native_install.c` | `133a110` | `uninstall` follows a symlinked directory component recorded inside the prefix and removes a file outside the prefix; trusted-prefix boundary requires defense-in-depth openat/no-follow. | **CONFIRMED** — low hardening; product owner |
| SEC-012 | Low (hardening) | Product native installer manifest validator | `133a110` | `valid_member` accepts a trailing-slash entry (`bin/tool/`) despite documented empty-component rejection; manifest is removed/install returns success without removing the file (no prefix escape). | **CONFIRMED** — low hardening; product owner |
| SEC-013 | Low (hardening) | Product native installer manifest parser | `133a110` | An embedded NUL truncates a manifest line in C (`fgets`/`strlen`), accepting a malformed entry and removing the truncated in-prefix file (victim outside intact). | **CONFIRMED** — low hardening; product owner |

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
- **Q13 re-verification at `b9ef892` (FIXED/VERIFIED; Security run
  `51671982172`, Q13 run `51672185994`):** the candidate added a single
  `#if defined(__clang__) __attribute__((no_sanitize("function")))` wrapper
  `lnc_call_lua` around the indirect JIT entry (`luanc_rt.c:1337-1350`).
  Clang and gcc ASan+UBSan `-O0` both execute `q13_sanitizer_triage.lua`
  direct-JIT case with exact `step1..step4` stdout (`rc=0`, no sanitizer);
  sanitized `run_dynamic_tests.lua` 7/7 and sanitized x86-64
  `run_jit_backend_tests.lua` 4/4 pass. Remaining sanitizer failures are
  solely the SEC-008 close-path UAF (cache refusal/fuzz-seed/JIT-audit/
  runtime-matrix/triage), not `lnc_call`. The internal fastlib build still
  strips `LUANC_CFLAGS`; scope note documented and sanitizer evidence still
  detects SEC-008. Owner CI `luanc` at docs head `a067f4f` (run
  `51660864209`) shows all Linux jobs incl. ASan+UBSan differential success;
  only the macOS job is cancelled, so it is not a fully green checkpoint.
- **Verification status (historical Q12):** CONFIRMED open at `007d5f4`; Q12
  exact triage and final Security Lab evidence in
  `../reports/SECURITY_ASSESSMENT_007d5f4.md`. **Q13 status: FIXED/VERIFIED
  at `b9ef892`** (see Q13 report and `SECURITY_ASSESSMENT_b9ef892.md`).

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
- **Q13 independent reproduction at `b9ef892` (STILL OPEN; Security run
  `51671982172`, Q13 run `51672185994`):** `lnc_jit_closestate` still has the
  same loop freeing kind-2/4/5 nodes followed by
  `if (head && head->kind == 6)` (`luanc_rt.c:3779:21`, freed at `:3773:7`).
  Both clang and gcc ASan+UBSan `-O0` reproduce `heap-use-after-free` on:
  sanitized cache tests (18 pass, 1 fail `insecure cache`), sanitized fuzz
  (10 pass, 1 fail `seed.lncbin1` at host close), sanitized JIT/runtime audit
  (22 pass, 2 fail `cache.world-writable-refused` /
  `cache.symlink-not-laundered`), sanitized runtime matrix (16 pass, 1 fail
  `cache-refusal.world-writable-refused`) and sanitized triage (14 pass,
  1 fail `cache-refusal`). The cache-refusal host prints expected
  `load true true` then aborts at state close; fallback host with kind-6
  sentinel passes. Raw stdout/stderr preserved in the security artifacts.
- **Recommended remediation:** unchanged from below; fix the `head->kind`
  post-free read and add the ASan/UBSan regression (kind-5-only close and
  mixed 5/6/2 lists).
- **Verification status:** CONFIRMED open at `007d5f4`, **STILL CONFIRMED
  OPEN at `b9ef892`** — blocks Native Dynamic security acceptance. Q12
  evidence in `SECURITY_ASSESSMENT_007d5f4.md`; Q13 evidence in
  `SECURITY_ASSESSMENT_b9ef892.md`.

## SEC-009 — Lua installer uninstall follows symlinked directory in prefix

- **Affected component:** `tools/dist.lua` `cmd_uninstall` at
  product-engineering `133a110` (Q13).
- **Defensive reproduction:** independent `quality/product/audit.py`
  (`lua.uninstall.symlink-directory-escape`, final Q13 run evidence): with
  `prefix/linkdir` a symlink to an outside directory containing
  `victim.txt`, manifest entry `linkdir/victim.txt` made `dist.lua uninstall`
  remove the outside file and exit 0. (Lua `cmd_install` was not separately
  tested for the same symlink shape.)
- **Security impact/trust boundary:** Low hardening; prefix is owned by the
  installing user and path confinement is documented as a product boundary.
  Requires write access to the trusted prefix or a shared prefix; no
  cross-user/same-user privilege escalation claim.
- **Remediation:** reject symlinked path components under prefix during
  install/uninstall (openat with no-follow/realpath containment), or document
  trusted-prefix requirement explicitly; add symlink regression to product
  tests.
- **Status:** CONFIRMED low hardening open at `133a110`.

## SEC-010 — Native installer follows pre-existing stage symlink

- **Affected component:** `tools/native_install.c` `remove_tree`/stage setup
  at `133a110`.
- **Defensive reproduction:** `native.install.stage-symlink-followed`: a
  pre-existing `prefix/.luamake-native.stage` symlink to an outside directory
  caused install's `remove_tree(stage)`/copy tree to traverse the symlink and
  delete the outside victim file (rc 0). No prefix escape via manifest.
- **Remediation:** use `lstat` on transaction directories and refuse
  symlinks; unlink symlink itself rather than `opendir` following it; add
  regression to `tests/dist_product.py`/C audit.
- **Status:** CONFIRMED low hardening open at `133a110`.

## SEC-011 — Native uninstall follows symlinked manifest directory

- **Affected component:** `tools/native_install.c` `uninstall_prefix` at
  `133a110`.
- **Defensive reproduction:** `native.uninstall.symlink-directory-escape`:
  manifest entry `linkdir/victim.txt` with `prefix/linkdir` symlinked outside
  removed the outside file and returned 0.
- **Remediation:** resolve/validate every path component with `lstat`/no
  symlink traversal under prefix before unlink; reject unsafe prefixes.
- **Status:** CONFIRMED low hardening open at `133a110`.

## SEC-012 — Native manifest validator accepts trailing slash

- **Affected component:** `tools/native_install.c` `valid_member` at
  `133a110`.
- **Defensive reproduction:** manifest `bin/tool/` is accepted (rc 0);
  uninstall fails to unlink the tagged file (trailing slash) yet removes the
  manifest, contrary to documented "no empty/./.. components" validation.
  No path escape.
- **Remediation:** reject trailing slash and empty components; align C
  validator with Lua `safe_member`; add malformed-manifest tests.
- **Status:** CONFIRMED low hardening open at `133a110`.

## SEC-013 — Native manifest embedded NUL truncates entry

- **Affected component:** `tools/native_install.c` `load_manifest` at
  `133a110`.
- **Defensive reproduction:** a manifest line `bin/tool\0../victim.txt\n`
  is truncated at NUL by `fgets`/`strlen` to valid `bin/tool`; uninstall
  removes prefix/bin/tool and manifest, victim outside untouched. Malformed
  input accepted.
- **Remediation:** reject embedded NUL/short reads (`memchr` before newline),
  or parse with explicit byte length; align with Lua manifest parser; test.
- **Status:** CONFIRMED low hardening open at `133a110`.

## Remediation request tracking

Actionable requests were also placed in
`../reports/SECURITY_REMEDIATION_REQUEST.md` for the compiler/product owners.
Findings are closed only after source change and independent re-execution at
a new pinned revision. Q13 re-verification updated `SECURITY_FINDINGS.md` at
`b9ef892`/`133a110` and added the product findings SEC-009–SEC-013; the
remediation workflow is `../security/REMEDIATION_WORKFLOW.md` and blocking
criteria `../security/RELEASE_BLOCKING_CRITERIA.md`.
