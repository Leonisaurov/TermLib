# Q12 focused validation — standalone LuaNC direct x86-64 candidate

Date: 2026-12-24. Focused, independent Quality Lab validation of the
standalone LuaNC direct x86-64/JIT candidate requested in the Q12 pin. This
is **not** an ecosystem acceptance round; historical Q9 and Q11 pins,
evidence and verdicts are preserved unchanged.

## Pins and identity

| Item | Revision / identity |
| --- | --- |
| Candidate (`LUANC_REF`) | `feat/lua-native-compiler` `007d5f4eba1b0d510a12458a1b365374541eb3b0` |
| Previous G12.6 backend (`PREV_LUANC_REF`) | `feat/lua-native-compiler` `0fec9bd56d95ba2342f5cb929f6867fe497a0aed` |
| Product baseline (`PRODUCT_REF`) | `main` `e56c1ec5d51e65ecf9ad07fe724aa3e66c8debc9` (provenance/harness only; Q11 not repeated) |
| Q11 integrated product (history) | `eb797c0` (integration docs head `79b4cc0`); verdicts untouched |
| Candidate DYNABI / runtime / header | `luanc-dynamic-6` / `a709aa68cb8224ec` / `a92937fb809c3c75` |
| Previous G12.6 signatures | `f68ff7301de03aae` / `b9d2b8cb53836bab` |
| Q11 integrated signatures | `e15efcb726b4e995` / `ce4f032c1d64eb6c` (distinct) |
| Q12 pin | `quality/pins/q12.pin` |
| Security Lab pin | `quality/pins/security.pin` |

All executable work ran in GitHub Actions; nothing was compiled or fuzzed
on the developer host. Candidate owner CI at `007d5f4` is **not fully green**
(`luanc` run `51641267746`: ASan+UBSan differential failed, macOS cancelled;
`matrix` run `51641267765`: Lua 5.5 failed in LuaMake soak with
`orphan processes: 18586`).

## Campaign runs

| Run / job | Lab head | Result | Evidence |
| --- | --- | --- | --- |
| **Q12 final run `51653597309`** | `f5c2402` | core **success**, long **success**, perf **success**; sanitizers **failure** (SEC-007/008); findings **failure** (QA-036 dynamic timeouts) | artifacts `q12-core-51653597309`, `q12-long-51653597309`, `q12-findings-51653597309`, `q12-sanitizers-51653597309`, `q12-perf-51653597309`; selected raw evidence copied to `reports/q12-evidence/` |
| Q12 run `51651525868` | `71bae5e` | cancelled after lab L-026 environment/residual harness bug; core/long/perf results superseded | fixed in `f5c2402` |
| Q12 run `51650482209` | `a507ed5` | perf succeeded; cancelled to include harness fixes | superseded |
| Q12 run `51650322598` | `88378d4` | cancelled to include perf output fix | superseded |
| Q12 run `51644287760` | `2d2e05c` | core failed only on lab probe harness bugs; long job success | superseded by corrected harness |
| **Security Lab final run `51651530036`** (`profile=security`) | `71bae5e` | audit **success** (job `159658514743`); sanitizers **failure** (job `159658514326`, SEC-007/008) | artifacts `security-audit-51651530036`, `security-sanitizers-51651530036`; raw evidence under `reports/security-evidence/` |
| Security Lab initial run `51649463525` | `3053a36` | audit failed only on lab fuzz-field parser bug; sanitizer job failed SEC-007/008; triage script lab-return bug fixed at `71bae5e` | `security-audit-51649463525`; not final |

The Q12 final pin is at lab commit `f5c2402`; changes between runs were
lab-harness/report files only, never the candidate snapshot materialized
from `007d5f4`. Post-run remote note (after the final Q12 run): branch
`feat/lua-native-compiler` advanced to `a067f4f` (adding a G14 focused Q12
validation request for another implementation commit); that moving head was
**not** evaluated under Q12. Q12 evidence is only for pinned `007d5f4`; a new
pin and dispatch are required for any successor.

## Q12 core results (job `159665479584`, success)

All checks run against the materialized `007d5f4` snapshot via
`quality/scripts/setup.sh`; the public CLI/driver was used and no owner
implementation file was modified.

| Check | Executed result |
| --- | --- |
| Q12 ABI contract (`q12_abi.lua`) | **19/19 PASS** — DYNABI 6, runtime/header signatures match pin, differ from G12.6 and Q11 integrated; direct x64 modules and LNCJIT1/RX markers present |
| Unit-test inventory (`test_inventory.lua`) | **98/98 PASS** — 12 `test_*.lua` files, expected 98 `H.test` registrations, 0 skip/pending markers |
| Compiler unit tests | **98 passed, 0 failed** |
| Compiler differential gcc / clang | **40 passed, 0 failed** / **40 passed, 0 failed** |
| Native Dynamic tests | **5 passed, 0 failed** (including corrupt-cache rebuild, one fastlib build invocation) |
| Dynamic cache / ABI tests | **17 passed, 0 failed** (identity, content hash, corruption, permissions, mismatch rejection) |
| Project tests | **2 passed, 0 failed** |
| Independent direct-backend verification | **33 checks, 33 pass, 0 fail, 1 note** — direct vs C fallback (`LUANC_JIT=0`), LNCJIT1 vs ELF cache, no-child `strace` warm run, RX `mprotect`, mappings release, strict boundaries, separate-unit link/run; note: two-state `lnc_aot_pool`/`lnc_aot_run` API is integration-only |
| Independent L-026 probe | **12 checks, 12 pass, 0 fail** — `string.dump`/load, LNCBIN1, PUC 5.4 binary chunks, environments, readers, nested closures, documented PUC-loaded re-dump residual, strict boundary refusal |

The earlier Q12 core failure was a lab harness defect (old direct-backend
probe used an integration-only `lnc_aot_run` and nested `loadd` binding;
strict outputs compared boolean words incorrectly; L-026 dynamic host lacked
the `LUANC_BIN`/runtime/cache env and had to exclude the documented PUC-loaded
re-dump residual from exact comparison), corrected in the lab harness before
this final run. These were not candidate findings.

## Official `errors.lua` oracle and L-038 constructs

### `errors.lua` (`q12-errors-oracle`, job `159665479857`)

- PUC Lua 5.4.8 reference and LuaNC `007d5f4` both exit **0** with all
  official assertions passing.
- Raw stdout differs in exactly **3 lines** (lines 7–9):
  PUC `(expected stack overflow after 999962 calls)` vs LuaNC
  `(expected stack overflow after 9314 calls)`.
- The count is an implementation-dependent recursion-depth observable, not
  a Lua semantic value; only exact lines matching
  `^%(expected stack overflow after %d+ calls%)$` are normalized
  symmetrically, raw outputs preserved, all other lines/exit/assertions
  compared. Probe: **6 checks, 6 pass, 0 fail**; raw diff verified
  `only_stack=true normalized=true`.
- This does not close QA-003/QA-035/QA-036 and does not alter Q9/Q11
  baselines. Full reasoning: `reports/ERRORS_ORACLE_ANALYSIS.md`.

### L-038 `constructs.lua` (original 900 s budget, cold and warm)

Probe: `quality/compiler/l038_probe.lua --timeout=900 --warm=1`.
Final artifact (`q12-l038.json`): **8 checks, 8 pass, 0 fail**

| Condition | Exit | Elapsed s | User s | Sys s | Peak RSS KB | Cache files | Cache bytes | LNCJIT1 blobs | Derived ms/blob |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| cold | 0 | 336.97 | 296.50 | 37.61 | 229552 | 410396 | 602958481 | 205198 | 1.6422 |
| warm | 0 | 95.23 | 88.13 | 6.24 | 625932 | 410396 | 602958481 | 205198 | - |

Cache contained only LNCJIT1 blobs + `.hash` sidecars (`so=LNCJIT1=hash`,
`tmp=0`); cleanup removed **410,414 files / 612,488,769 bytes** and there
were no remaining files. Peak RSS in the warm run is higher than cold
(runtime cache/page residency); both conditions finished within the
unchanged 900 s budget.

## Findings stress (`q12-findings`, job `159665479955`)

Independent stress probes for inherited findings (full logs/JSON in the
`q12-findings-51653597309` artifact):

- QA-003: `coroutine.wrap` error-object stress (5 repeats × 500 rounds,
  deterministic seeds, GC steps, direct/discard/after-yield/nested/resume):
  **18 runs, 0 failures**; explicitly not closed without a zero-rate/cause
  proof.
- QA-035: official `coroutine.lua` repeated strict/dynamic under GC stress
  (15 runs per mode, stress 0/1/50): **strict 15/15, dynamic 15/15,
  0 failures**; explicitly not closed because historical intermittent
  finding needs cause/zero-rate proof.
- QA-036: official `calls.lua` repeated dynamic under GC stress (15 runs,
  stress 0/1/50): **15/15 runs failed with rc=124 timeout** (stdout stops at
  `testing functions and calls` / `testing tail calls`, stderr empty).
  This is a concrete open dynamic-hang/timeout symptom; QA-036 remains open
  and Q12 does not claim it closed.

Result: **14 checks, 13 pass, 1 fail** (the one fail is
`qa036.calls-dynamic.no-crash-or-hang`); job conclusion failure reflects that
open finding.

## Performance methodology (`q12-perf`, job `159665479862`)

Independent probe `quality/perf/backend.lua --samples=3` on one runner
(AMD EPYC 9V45, Linux 7.0.0-1024-azure x86-64), comparing PUC Lua 5.4,
LuaJIT, previous G12.6 LuaNC (`0fec9bd`) and candidate `007d5f4`. Conditions
are reported separately; timings are accepted only when exit code and stdout
match PUC. **Validity: compile=true, execution=true, dynamic=true.**

Representative results (medians from JSON/MD; GNU `time -e` has ~10 ms
resolution, so sub-10 ms medians read as 0.0 ms):

| Condition | Previous `0fec9bd` | Candidate `007d5f4` |
| --- | ---: | ---: |
| Strict compile `startup` / `fib` / `compile_workload` | 3.110 / 0.080 / 0.100 s | 1.560 / 0.080 / 0.100 s |
| Executable bytes `fib` / `startup` / `compile_workload` | 205904 / 201680 / 214408 | 206040 / 205912 / 214544 |
| Warm execution `gc` normal / `GCSTRESS=50` | 0.0 / 230.0 ms | 0.0 / 240.0 ms |
| End-to-end compile + first run `fib` | 30.0 ms | 30.0 ms |
| Dynamic 12 chunks cold / warm time | 1.280 / 0.080 s | 16.740 / 0.000 s |
| Dynamic cold / warm peak RSS | 28312 / 7868 KB | 229524 / 7556 KB |
| Dynamic cache bytes (24 files each) | 198444 | 16287 |
| Derived cold ms/chunk (cold−warm)/12 | 100.00 | 1395.00 |
| Native CLI build time for dynamic probe | 14.65 s | 13.96 s |

The candidate cold dynamic condition includes first-run build/load of the
in-process fast compiler and chunk compilation inside the dynamic host; no
separate fastlib-build decomposition is recorded. The harness separately
measured the native CLI executable build (13.96 s) outside the cold timing.
The warm cache is faster and much smaller than the previous ELF-module cache;
the derived cold ms/chunk figure is an end-to-end one-time cost, not an
asymptotic compiler stage measurement. No arbitrary threshold verdict is
applied; detailed medians/min/max and all workloads are in
`reports/q12-evidence/perf/q12-perf.json` and `.md`.

## Sanitizers and Security Lab (independent security acceptance is separate)

### Q12 sanitizer job (`q12-sanitizers`, job `159665479944`)

- **FAIL — blocking security findings `SEC-007` and `SEC-008`**: under clang
  ASan+UBSan `-O0`, direct Native Dynamic crashes in `lnc_call`
  (`luanc_rt.c:1499`) when invoking a JIT-created closure (`SEC-007`), and
  dynamic state close reads freed `head->kind` in `lnc_jit_closestate`
  (`luanc_rt.c:3738`) on cache-refusal/fallback hosts (`SEC-008`). In this
  job: sanitized dynamic 1/5 checks, cache tests fail, direct-backend 20/33
  (20 pass, 13 fail), fuzz 8/11, triage **6/9** (direct JIT SEGV, fallback
  and perm hosts close UAF, unsanitized control passes). Details in
  `reports/SECURITY_FINDINGS.md` and
  `reports/SECURITY_ASSESSMENT_007d5f4.md`; selected artifacts in
  `reports/q12-evidence/sanitizers/`.
- Unmodified unsanitized dynamic, cache, differential and direct-backend
  gates pass as above; these are sanitizer-reproducible memory-safety
  defects, not ordinary semantic mismatches.

### Security Lab final run (`profile=security`, run `51651530036`, lab `71bae5e`)

- **Audit job `159658514743`: SUCCESS** — ABI 19/19; JIT audit 20/27 pass +
  7 notes; direct backend 33/33 +1 note; bounded fuzz 11/11; resources 11
  checks (9 pass + 2 notes); product security audit 15/15; native audit
  17/17; ecosystem static audit pass=5 fail=0 info=13.
- **Sanitizer job `159658514326`: FAILURE** — ASan/UBSan fuzz 9/11,
  dynamic tests 1/5, cache tests fail, JIT audit 12/27, and the focused
  direct-JIT/fallback/control/perm triage **6 checks pass, 3 fail**:
  sanitized direct JIT SEGV at `lnc_call:1499` after `step1 1 1`;
  sanitized fallback executes all `step1..step4` then hits close UAF
  `SEC-008`; sanitized cache-refusal host hits `SEC-008`; unsanitized
  control passes. Artifacts: `security-audit-51651530036`,
  `security-sanitizers-51651530036`. Findings register:
  `reports/SECURITY_FINDINGS.md`; assessment:
  `reports/SECURITY_ASSESSMENT_007d5f4.md`; raw evidence copied under
  `reports/security-evidence/`.

## Focused verdict and preserved history

- **Candidate core semantics (focused, Linux x86-64): PASS for the executed
  Q12 scope** — ABI identity, 98 unit tests, gcc/clang differential 40/40,
  dynamic 5/5, cache/ABI 17/17, project 2/2, direct backend, L-026 (12/12),
  L-038 constructs under budget (8/8). This is focused evidence, not full
  ecosystem acceptance.
- **Errors oracle:** `errors.lua` semantic assertions pass; only the
  documented implementation-dependent stack-depth count line differs
  (3 lines), raw-preserved and symmetrically normalized.
- **Strict AOT / Native Dynamic historical verdicts remain unchanged**
  (Q9/Q11 evidence and pins untouched). At `007d5f4`, the new direct JIT
  path is Native Dynamic; **Native Dynamic security acceptance is BLOCKED
  by `SEC-007`** (direct-JIT sanitizer SEGV) and **`SEC-008`** (close-path
  UAF) plus open hardening findings `SEC-001`–`SEC-003`; Strict AOT has no
  JIT exposure in the executed sanitized differential but the historical
  rejection is not overturned by this focused round.
- **Candidate owner CI is not green at `007d5f4`**: Lua 5.5 LuaMake soak
  failure and ASan+UBSan failure (plus cancelled macOS).
- No merge to `main`, no release/publish, no modification of other agents'
  branches; historical Q9/Q11 reports, pins and evidence are preserved.

## Limitations

- Linux x86-64 CI only; macOS/Windows and physical ARM64 were not executed
  independently here; candidate direct JIT exists only for x86-64 Linux.
- No sandbox/isolation claim; Native Dynamic executes arbitrary Lua/native
  I/O with process privileges (`SEC-004`).
- Resource/cache and native-cache trust limits (`SEC-001`, `SEC-002`,
  `SEC-003`, `SEC-006`, `SEC-008`) are documented as memory-safety/
  hardening/architectural findings, not exploits; no exploit payloads were
  created.
- Owner CI, pinned snapshots and lab reports are distinct sources of
  evidence; branch names were never used as proof.
