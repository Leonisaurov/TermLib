# Security assessment — remediation candidate LuaNC `b9ef892` (Q13 Security Lab)

Date: 2026-12-24. Independent Quality Lab Security Lab assessment, separate
from semantic conformance, performance and ecosystem acceptance. Historical
Q9/Q11/Q12 verdicts, pins and evidence are preserved unchanged.

## Pins and campaigns

| Item | Exact identity |
| --- | --- |
| Compiler implementation (`LUANC_REF`) | `b9ef8926becccf5e8e9d69d3ce7264ff8eb2c55a` (`feat/lua-native-compiler`) |
| Request/docs commit (`REQUEST_DOCS_REF`) | `a067f4f881982a76f0e9851b8a529e495a0414e8` |
| Product-engineering (`PRODUCT_REF`) | `133a110d97256a5e2ebfbedde653c1997c54fa4d` (based on integration `79b4cc0`) |
| Integration reference (`INTEGRATION_REF`) | `79b4cc0f843703625baf041d4576785b3799e7db` |
| Previous compiler (`PREV_LUANC_REF`) | `007d5f4eba1b0d510a12458a1b365374541eb3b0` |
| DYNABI / runtime / header | `luanc-dynamic-6` / `e6489cbde9343099` / `14a3c3488b6d6ac6` |
| Security pin | `quality/pins/q13-security.pin` (SHA-256 `9f177aa78feac84c7ade2533c1b183eda0657003cd329d23c799626a644ce133`) |
| Final Security run | `51671982172` at lab `a75b88f` (`profile=q13-security`) |

Campaign jobs:

| Job | GitHub job ID | Result |
| --- | --- | --- |
| Q13 Security Lab audit | `159726348528` | **SUCCESS**: ABI 36 checks/34 pass/2 notes; JIT audit 29 checks/24 pass/0 fail/5 notes; runtime matrix 18 checks/17 pass/1 note; direct backend 33/33+1 note; fuzz 11/11; resource 12 checks/10 pass/0 fail/2 notes; product audit 15/15; product boundary 23/23 + 5 low findings; native audit 17/17; ecosystem static pass=5 fail=0 info=13; gate passed |
| Q13 Security sanitizers (clang) | `159726348883` | **FAILURE**: SEC-008 close-path UAF only; SEC-007 direct JIT fixed |
| Q13 Security sanitizers (gcc) | `159726348941` | **FAILURE**: same SEC-008 close-path UAF; SEC-007 fixed under gcc too |

Raw artifacts: `security-q13-audit-51671982172`,
`security-q13-sanitizers-clang-51671982172`,
`security-q13-sanitizers-gcc-51671982172` (selected copies in
`quality/reports/q13-security-evidence/`). A 2026-12-24 Q13 compiler run
`51672185994` at lab `164ede7` independently reproduces the same SEC-008
sanitizer failures while all unsanitized compiler/product gates pass.

Owner CI at the docs head `a067f4f`: `luanc` run `51660864209` shows every
Linux job (including `ASan + UBSan differential`, both sanitizer
suites, direct AArch64 QEMU harness, Bionic QEMU) success, but the macOS
(clang) job was cancelled, so it is **not a fully green checkpoint**;
`matrix` run `51660864155` is success. Product-engineering `133a110` owner CI
is green (`G10 integration` `51659148941`, `matrix` `51659139693`).

## Blocking finding status

### SEC-007 — FIXED/VERIFIED at `b9ef892`

The source adds one clang-only wrapper
`__attribute__((no_sanitize("function"))) static int lnc_call_lua(...)`
around the indirect call into JIT-generated Lua functions
(`luanc_rt.c:1337–1350`). Independent execution under both sanitizer
compilers (`CC=clang` and `CC=gcc`,
`LUANC_CFLAGS="-fsanitize=address,undefined -fno-omit-frame-pointer -g -O0"`,
`ASAN_OPTIONS=detect_leaks=0:abort_on_error=1`,
`UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1`) shows:

| Probe | clang | gcc |
| --- | --- | --- |
| Direct-JIT triage (`q13_sanitizer_triage` direct-jit case) | **PASS** rc 0 exact `step1..step4`, no sanitizer | **PASS** rc 0 exact, no sanitizer |
| External fallback (`LUANC_JIT=0`) / control | PASS rc 0 exact | PASS rc 0 exact |
| Sanitized `run_dynamic_tests.lua` | **7 passed, 0 failed** | **7 passed, 0 failed** |
| Sanitized x86-64 JIT harness (`run_jit_backend_tests.lua`) | **4 passed, 0 failed** (23 programs, 15 malformed blobs, multistate, lifecycle) | **4 passed, 0 failed** |
| Budget-0 memory-only/lifecycle/binary-roundtrip triage cases | PASS rc 0 no sanitizer | PASS rc 0 no sanitizer |
| Remaining failing cases | only cache-refusal/close-with-kind-5 (SEC-008) | same |

The old Q12 crash site `lnc_call:1499` is no longer reproduced under either
sanitizer compiler. The internal fastlib build still strips `LUANC_CFLAGS`
for its own translation unit (`lnc_jit_build_fastlib`, documented in the
source); host runtime/helpers and the JIT harness remain sanitized, and the
sanitizer runs still detect the independent SEC-008 defect, so this coverage
limitation is recorded rather than claimed as full runtime coverage.

### SEC-008 — CONFIRMED STILL OPEN at `b9ef892` (BLOCKING)

Source still reads `head->kind == 6` after the loop that freed `head`
(`compiler/src/luanc/backend/c/runtime/luanc_rt.c`, function
`lnc_jit_closestate`; ASan reports read at line 3779:21, freed at 3773:7).
Both sanitizer compilers fail the same independent probes:

| Probe (both compilers) | Result |
| --- | --- |
| Sanitized `run_dynamic_cache_tests.lua` | **18 passed, 1 failed** — `FAIL insecure cache` exits 134 at close; expected cache-refusal output printed first; ASan heap-use-after-free at `lnc_jit_closestate:3779` (free `:3773`), allocated from `lnc_dump_node_add`/`lnc_register_dump`; all 18 other cache checks incl. budget 0/tiny/corruption pass |
| Sanitized `fuzz_binary.lua` (24 source / 32 binary mutations) | **10 passed, 1 failed** — `seed.lncbin1` host exits 134 at close; source mutations 24/24, binary mutations 32/32 and cache metadata handled |
| Sanitized `q13_jit_audit.lua` | **22 passed, 2 failed, 5 notes** — `cache.world-writable-refused` and `cache.symlink-not-laundered` print exact `load true true true` then abort 134; maps/W^X/corrupt rebuild/strict probes pass |
| Sanitized `q13_runtime_matrix.lua` | **16 passed, 1 failed, 1 note** — `cache-refusal.world-writable-refused` prints exact `load true true true` then exits 134 with ASan heap-use-after-free; default/warm, budget 0/tiny/mid, fallback, corruption and lifecycle GC-stress pass |
| Sanitized `q13_sanitizer_triage.lua` | **14 passed, 1 failed** — `cache-refusal.expected-output-no-sanitizer` rc=134 at close; direct JIT, fallback, budget-zero, lifecycle, binary and unsanitized control pass |
| Raw ASan stack (clang/gcc) | `heap-use-after-free`, `#0 lnc_jit_closestate luanc_rt.c:3779:21`, freed `:3773:7`, allocated `lnc_dump_node_add:3139` / `lnc_register_dump:3154` |

**Security acceptance for Native Dynamic remains BLOCKED by SEC-008.** The
defect is not a sandbox escape claim; a valid dynamic host that refuses a
non-private cache (or closes with kind-5 modules and no kind-6 JIT-index
sentinel) triggers use-after-free at state close. A one-line fix (capture
`head_is_index` before the loop or unlink the kind-6 sentinel before freeing)
plus a sanitized regression is still required.

## Audit evidence (unsanitized, both compilers/host Linux x86-64)

- **ABI/identity (`security-q13-abi`):** DYNABI `luanc-dynamic-6`, runtime
  `e6489cbde9343099`, header `14a3c3488b6d6ac6`; distinct from Q12
  `a709aa68cb8224ec`/`a92937fb809c3c75` and Q11
  `e15efcb726b4e995`/`ce4f032c1d64eb6c`; x64+arm64 backend modules present;
  LNCJIT1 v3/72-byte descriptor checks, default 16 MiB budget
  (`LUANC_DYNCACHE_BUDGET`, `0` memory-only), W^X R+X mprotect and
  `__builtin___clear_cache`, one `no_sanitize("function")` annotation.
- **JIT/runtime policy (`security-q13-jit-audit`):** **29 checks, 24 pass,
  0 fail, 5 notes** — no PROT_WRITE|PROT_EXEC; initial RW/final RX; mprotect
  failure unmaps; both architecture guards + clear_cache; private cache
  owner/mode checks; 0700 creation; chunk content hash verification; budget
  declared; LNCJIT1 64-bit bounds; maps anonymous RX appears/released after
  GC/no RWX; world-writable and symlink caches refused; insecure fastlib dir
  not used; corrupt chunk rebuilt; strict artifact contains no LNCJIT1/
  fastlib/JIT markers. Notes record SEC-002 fastlib hash gap, SEC-003 partial
  parser hardening, no sandbox, SEC-008 static head read, fastlib flag
  stripping caveat.
- **Independent runtime matrix (`security-q13-runtime`):** **18 checks, 17
  pass, 0 fail, 1 note** — default cache 17 LNCJIT1 blobs/34 files/143,360
  allocated bytes; warm reuse; budget 0/tiny zero files; 64 KiB mid budget 16
  files/69,632 bytes; fallback 17 ELF modules; cache refusal 0 files; corrupt
  blob rebuilt; memory-only GC stress matches PUC.
- **Direct backend (`security-q13-direct`):** **33/33 +1 note** — direct vs
  fallback, LNCJIT1 vs ELF, strace no-child warm run and RX mprotect, maps
  lifecycle, corrupt/missing hash rebuild, compiler/flags identity, strict
  boundary, separate-unit link/run.
- **Bounded fuzz (`security-q13-fuzz`):** **11/11** — source mutations 24
  (5 compiled/19 rejected/0 errors), binary mutations 32 (2 compiled/30
  rejected/0 errors), cache metadata 5 cases safe, no crash/hang unsanitized.
- **Resource probe (`security-q13-resources`):** **12 checks, 10 pass,
  0 fail, 2 notes** — 64 unique chunks: 128 files/90,487 bytes, FD 6→6, RX
  mappings 0→0, retained 16 closures hold 65,536 RX bytes, stack overflow
  catchable, cleanup removes 128 files. Note: default 16 MiB admission bounds
  cache disk; no per-chunk compile quota and closure mappings live until GC.
- **Product/dynamic security audit (`security-q13-product-audit`): 15/15**;
  **product boundary audit:** 23/23 + 5 low findings SEC-009–SEC-013;
  **native audit:** 17/17; **ecosystem static audit:** pass=5 fail=0 info=13
  (SEC-005 remains open: compiler/integration workflows lack top-level
  `permissions:` and six action@tag references remain).

## Product-engineering findings (SEC-009–SEC-013; low hardening at `133a110`)

Independent `quality/product/audit.py` (both Q13 product and Security runs)
tested tampered manifests and symlink placement under the documented
trusted-prefix boundary. No prefix-escaping manifest traversal was found in
the Lua or C manifest validators (path `../`, absolute, `.`/`..`, backslash,
`//`, duplicate entry cases all reject before deletion). Five low hardening
gaps remain:

- **SEC-009:** Lua `dist.lua` uninstall follows a symlinked directory
  component inside the prefix; an outside file can be removed (rc 0).
- **SEC-010:** native installer follows a pre-existing
  `.luamake-native.stage` symlink to an outside directory during
  `remove_tree`/staging; outside victim deleted (rc 0).
- **SEC-011:** native uninstall follows a symlinked manifest directory
  component and removes an outside file (rc 0).
- **SEC-012:** native `valid_member` accepts a trailing-slash manifest entry
  (`bin/tool/`), contrary to documented empty-component rejection; manifest
  removed, installed file remains, no prefix escape.
- **SEC-013:** embedded NUL in a native manifest line truncates at NUL and is
  accepted as a valid shorter entry; victim outside intact.

Remediation: reject/refuse symlinked path components under the prefix
(`lstat`/`openat` no-follow/realpath containment), reject trailing slash and
embedded NUL in C parsing, add regressions. These are low defense-in-depth
items under the trusted-prefix model, not claims of cross-user privilege
escalation; they are handed to product-engineering.

## Verdict

- **SEC-007:** **FIXED/VERIFIED** at `b9ef892` under clang and gcc
  ASan+UBSan `-O0` (direct JIT, sanitized dynamic 7/7, JIT harness 4/4).
- **Native Dynamic security acceptance:** **BLOCKED at `b9ef892` by SEC-008**
  (confirmed heap-use-after-free at state close on both compilers). Low
  hardening items SEC-002/SEC-003/SEC-005 and product SEC-009–SEC-013 remain
  open/documented; SEC-001 is mitigated by the 16 MiB default budget with
  remaining resource limits.
- **Strict AOT:** historical Q9/Q11 rejection is not overturned by this
  focused round; the unsanitized strict audit/artifact checks pass, and the
  strict path does not compile the dynamic close code. No ecosystem
  acceptance is claimed; Q11 Interop/LÖVE history remains unchanged.
- Remediation workflow and blocking criteria are documented in
  `quality/security/REMEDIATION_WORKFLOW.md` and
  `quality/security/RELEASE_BLOCKING_CRITERIA.md`.

## Scope limits

Linux x86-64 CI only; AArch64 JIT harness/qemu is emulation (not physical
ARM64/Android hardware or full ARM64 fastlib loading). No exploit payloads or
external-system tests. No sandbox/authenticity claim; same-user cache/module
trust assumptions SEC-002/SEC-006 remain.
