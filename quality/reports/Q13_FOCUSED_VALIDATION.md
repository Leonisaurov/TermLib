# Q13 focused validation — LuaNC remediation candidate `b9ef892` and product-engineering `133a110`

Date: 2026-12-24. Remediation-driven independent Quality Lab validation of the
standalone LuaNC candidate `b9ef892` (x86-64 + AArch64 direct backends, LNCJIT1
v3, bounded chunk cache, binary/lifecycle tests), the product-engineering
candidate `133a110` based on Q11-validated integration `79b4cc0`, and a
separate permanent Security Lab assessment. This is a focused round, **not**
full ecosystem acceptance; historical Q9/Q11/Q12 pins, evidence and verdicts
are preserved unchanged.

## Pins and identities

| Item | Exact revision / identity |
| --- | --- |
| Compiler implementation (`LUANC_REF`) | `feat/lua-native-compiler` `b9ef8926becccf5e8e9d69d3ce7264ff8eb2c55a` |
| Request/docs commit (`REQUEST_DOCS_REF`) | `a067f4f881982a76f0e9851b8a529e495a0414e8` |
| Product-engineering (`PRODUCT_REF`) | `feat/product-engineering` `133a110d97256a5e2ebfbedde653c1997c54fa4d` |
| Integration reference (`INTEGRATION_REF`) | `integration/g10-luanc` `79b4cc0f843703625baf041d4576785b3799e7db` |
| Previous compiler (`PREV_LUANC_REF`) | `feat/lua-native-compiler` `007d5f4eba1b0d510a12458a1b365374541eb3b0` |
| Candidate DYNABI / runtime / header | `luanc-dynamic-6` / `e6489cbde9343099` / `14a3c3488b6d6ac6` |
| Q12 previous signatures | `a709aa68cb8224ec` / `a92937fb809c3c75` |
| Q11 integrated signatures | `e15efcb726b4e995` / `ce4f032c1d64eb6c` (distinct) |
| Q13 pin | `quality/pins/q13.pin` |
| Q13 Security pin | `quality/pins/q13-security.pin` |
| Final Q13 run | `51672185994` at lab `164ede7` (`profile=q13`) |
| Final Q13 Security run | `51671982172` at lab `a75b88f` (`profile=q13-security`) |

Candidate docs head `a067f4f` owner CI: `matrix` run `51660864155` **success**;
`luanc` run `51660864209` all Linux jobs incl. `ASan + UBSan differential`
success but macOS (clang) cancelled, so not fully green. Product `133a110` CI
is green (`G10 integration` `51659148941`, `matrix` `51659139693`). All
executable work ran in GitHub Actions; no heavy local compilation was done.

## Q13 focused campaign (`51672185994`, lab `164ede7`)

| Job | GitHub job ID | Result |
| --- | --- | --- |
| `q13-core` — ABI, tests, differential, JIT x64/AArch64, runtime matrix | `159727028427` | **SUCCESS** |
| `q13-long` — errors oracle, calls/locals/gc, bounded constructs | `159727028350` | **SUCCESS** |
| `q13-findings` — QA-003/QA-035/QA-036 stress | `159727028255` | **FAILURE** — QA-036 `calls.lua` dynamic GC-stress **11/15 runs time out (rc=124)** (13/14 checks pass; open finding) |
| `q13-perf` — performance methodology | `159727028459` | **SUCCESS** |
| `q13-product` — product-engineering independent audit | `159727028353` | **SUCCESS** (all ten checks; 5 low hardening findings recorded) |
| `q13-product-native` — native distribution restore/use | `159727028414` | **SUCCESS** |
| `q13-sanitizers (clang)` | `159727028357` | **FAILURE** — SEC-007 fixed; SEC-008 close UAF remains blocker |
| `q13-sanitizers (gcc)` | `159727028000` | **FAILURE** — SEC-007 fixed; SEC-008 close UAF remains blocker |

Selected artifacts and raw logs are preserved in
`quality/reports/q13-evidence/` (and the full artifacts named
`q13-*-51672185994`). Development runs before the lab probe fixes
(`51664490816`, `51664757457`, `51668196140`, `51671982159`) are superseded
and not used as acceptance evidence; they only exposed lab-side defects
(probe pattern/wiring, gate executable bit, input-fuzz shared-empty-table
mutation), corrected in lab commits `e43ea16`..`164ede7`.

## Core results (`q13-core`, job `159727028427`)

| Check | Executed result |
| --- | --- |
| ABI/architecture contract (`q13_abi.lua`) | **36 checks, 34 pass, 0 fail, 2 notes** — DYNABI 6, runtime `e6489cbde9343099`, header `14a3c3488b6d6ac6`; distinct from Q12/Q11; x64+arm64 modules; LNCJIT1 v3/72-byte descriptors, default 16 MiB budget/`0`, W^X RX mprotect, AArch64 `__builtin___clear_cache`, one `no_sanitize("function")` wrapper; notes document fastlib flag-stripping caveat and static close-state head read |
| Unit-test inventory (`test_inventory.lua`) | **98/98 PASS** — 12 `test_*.lua` files, 98 `H.test` registrations, 0 skip/pending markers |
| Compiler unit tests (`run_tests.lua`) | **98 passed, 0 failed** |
| Differential gcc / clang (`run_differential.lua`) | **40/40** / **40/40** |
| Native Dynamic (`run_dynamic_tests.lua`) | **7 passed, 0 failed** — incl. PUC binary chunks, memory-only GC/coroutine lifetime, corrupt-cache rebuild |
| Dynamic cache/ABI (`run_dynamic_cache_tests.lua`) | **19 passed, 0 failed** — budget 0/tiny, corruption, concurrency, permissions, mismatch rejection |
| Project tests (`run_project_tests.lua`) | **2 passed, 0 failed** |
| Distribution tests (`run_dist_tests.lua`) | **12 passed, 0 failed** |
| Strict AOT audit (`compiler/tools/aot_audit.lua`) | **strict-AOT audit passed** |
| Direct x86-64 harness (`run_jit_backend_tests.lua`, x64) | **4 passed, 0 failed** — 23 programs, 15 malformed mutations, multi-state isolation, GC/reopen lifecycle |
| Direct AArch64 harness via QEMU (`run_jit_backend_tests.lua`, arm64/QEMU) | **4 passed, 0 failed** — same 23 programs/15 mutations/multistate/lifecycle under emulation; **emulated Bionic/glibc QEMU, not physical ARM64/Android hardware or full ARM64 fastlib** |
| Independent runtime matrix (`q13_runtime_matrix.lua`) | **18 checks, 17 pass, 0 fail, 1 note** — default 17 LNCJIT1 blobs/34 files/143,360 allocated bytes; warm reuse; budget 0/tiny no files; 64 KiB mid budget 16 files/69,632 bytes; fallback 17 ELF/34 files; cache refusal 0 files (load reports non-private error); corrupt blob rebuilt; memory-only GC stress matches PUC |
| Independent L-026 binary chunk probe (`l026_probe.lua`) | **12 checks, 12 pass, 0 fail** — string.dump/load, LNCBIN1, PUC 5.4 binary chunks, envs/readers/closures, documented PUC-loaded re-dump residual, strict boundary |

## Long official probes (`q13-long`, job `159727028350`)

### `errors.lua` oracle (6 checks, 6 pass)

PUC Lua 5.4.8 and LuaNC `b9ef892` both exit 0 with all assertions passing.
Raw stdout differs only at lines 7–9: PUC `(expected stack overflow after
999962 calls)` vs LuaNC `(expected stack overflow after 9314 calls)`. Only
exact lines matching `^%(expected stack overflow after %d+ calls%)$` are
symmetrically normalized; raw outputs preserved; all other lines/exit/assertions
compared. Evidence: `q13-errors-oracle.json`, raw `.stdout/.stderr` files.

### Official `calls.lua`, `locals.lua`, `gc.lua` in Native Dynamic

`quality/oracle/run_official.lua --mode=dynamic --files=calls,locals,gc
--timeout=900`, with runtime env (`LUANC_BIN`, `LUANC_RUNTIME_DIR`, `CC=cc`,
private `LUANC_DYNCACHE`): **3 files, 3 pass, 0 skip, 0 known, 0 NEW, 3 XPASS**
— all three previously failing/timing-out results pass at `b9ef892` (an
improvement over the Q13 baseline; XPASS retained for promotion review). A
first probe run without dynamic runtime env produced expected environment
failures (`sh: luanc: not found`), corrected as a lab setup bug, not a
candidate finding.

### L-038 `constructs.lua` under 900 s and default 16 MiB cache budget

Probe `q13_l038_probe.lua --timeout=900 --warm=1 --budget=16777216`.
Evidence: `q13-l038.json`, `.md`, raw reference/cold/warm stdout/stderr.

| Condition | Exit | Elapsed s | User s | Sys s | Peak RSS KB | Cache files | File alloc bytes | Total du bytes | Apparent bytes | LNCJIT1 | Hash | tmp |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| cold | 0 | 261.97 | 247.04 | 14.62 | 268436 | 4082 | 16773120 | 16957440 | 3996478 | 2041 | 2041 | 0 |
| warm | 0 | 211.02 | 200.91 | 9.70 | 102284 | 4082 | 16773120 | 16957440 | 3996478 | 2041 | 2041 | 0 |

Result: **11 checks, 11 pass, 0 fail**. Default 16 MiB admission budget bounds
allocated cache-file bytes at 16,773,120 ≤ 16,777,216; directory metadata
adds 184,320 total du bytes; 4,082 files = 2,041 LNCJIT1 blobs + 2,041 hash
sidecars, no tmp files; cleanup removed 4,100 files/27,693,056 file-allocated
bytes and left no cache dirs. Both runs exit 0 under 900 s (cold peak RSS
268,436 KB, warm 102,284 KB); raw stdout matches PUC exactly in this run
(both sampled official sweep 0; the probe symmetrically normalizes only the
official suite's intentional `_ENV.GLOB1 = math.random(0,1)` line
`testing short-circuit optimizations (0|1)` and preserves raw stdout; any
other difference fails). This replaces the old exact-match flake where PUC
and LuaNC independently sample 0/1.

## Findings stress (`q13-findings`, job `159727028255`)

Independent stress (5 repeats × 3 GC stress settings for official files;
QA-003 18 runs across O0/O1/O2 × 3 seeds × GC 0/50): QA-003 **18 runs, 0 failures** (not closed without cause/zero-rate
proof); QA-035 official `coroutine.lua` strict/dynamic **15/15 each, 0
failures** (still open intermittent history); QA-036 official `calls.lua`
dynamic under GC stress: **15 runs, 11 failures**, all `rc=124` timeouts
stuck at `testing functions and calls`/`testing tail calls` (4 clean runs;
summary in `q13-findings-stress.json/.md`); the job is red because this
finding is not closed. A clean QA-003/QA-035 round does not close historical
intermittent findings.

## Sanitizers and Security Lab (independent security acceptance separate)

Full details in `quality/reports/SECURITY_ASSESSMENT_b9ef892.md`; findings
register `quality/reports/SECURITY_FINDINGS.md`.

- **SEC-007 FIXED/VERIFIED at `b9ef892`:** clang and gcc ASan+UBSan `-O0`
  direct-JIT triage exact output/no sanitizer; sanitized dynamic tests **7/7**,
  x86-64 JIT harness **4/4**; internal fastlib build still strips
  `LUANC_CFLAGS` (documented coverage caveat; host/helpers/JIT harness
  sanitized). Old `lnc_call:1499` crash no longer reproduces.
- **SEC-008 STILL OPEN — Native Dynamic security BLOCKED:** both compilers
  report ASan `heap-use-after-free` at `lnc_jit_closestate`
  (`luanc_rt.c:3779:21`, freed `:3773:7`) on cache-refusal/close-with-kind-5
  hosts: cache tests 18 pass/1 fail, fuzz 10 pass/1 fail, JIT audit 22 pass/
  2 fail, runtime matrix 16 pass/1 fail, triage 14 pass/1 fail; raw
  stdout/stderr preserved. Fix remains capture/unlink before free.
- **Security audit (final run `51671982172`):** audit job **success** (ABI
  36/34+2 notes; JIT audit 29/24+5 notes; runtime matrix 18/17+1 note; direct
  33/33+1 note; fuzz 11/11; resources 12/10+2 notes; product audit 15/15;
  product boundary 23/23+5 low findings; native 17/17; ecosystem static
  pass=5 fail=0 info=13); sanitizer jobs **failure** solely SEC-008.
- **SEC-001 partial/mitigated:** default 16 MiB cache budget and `0`
  memory-only verified; no per-chunk compile quota or closure RX-map bound.
- **SEC-002 / SEC-003 / SEC-005:** fastlib hash gap open (low); LNCJIT1 v3
  descriptor/table/source/fixup 64-bit bounds improved, alignment/overlap
  remains (low partial); compiler/integration workflows still lack top-level
  `permissions:` and use 6 tag-pinned actions (low).
- **Product findings SEC-009–SEC-013 (low hardening at `133a110`):** Lua
  uninstall follows a symlinked prefix directory; native installer
  follows pre-existing stage symlink to outside; native uninstall follows
  symlinked manifest directory; C `valid_member` accepts trailing slash;
  embedded NUL truncates a manifest line. All confirmed by independent
  `quality/product/audit.py` with outside victims; prefix ownership remains
  documented trust boundary; no prefix-escaping lexical manifest path
  traversal passed the Lua or C validators.

## Performance methodology (`q13-perf`, job `159727028459`)

Independent `quality/perf/backend.lua --samples=3` on one runner
(`Intel Xeon 6975P-C`, Linux 7.0.0-1021-aws x86-64), PUC Lua 5.4.8, LuaJIT,
previous `007d5f4`, candidate `b9ef892`; validity **compile=true,
execution=true, dynamic=true**.

| Measurement | Previous `007d5f4` | Candidate `b9ef892` |
| --- | ---: | ---: |
| Strict compile median `startup` / `fib` / `tables` / `strings` / `gc` / `compile_workload` (s) | 2.87 / 0.09 / 0.08 / 0.08 / 0.07 / 0.11 | 1.66 / 0.09 / 0.08 / 0.08 / 0.07 / 0.11 |
| Executable bytes `fib` / `startup` / `compile_workload` | 206040 / 205912 / 214544 | 206080 / 205952 / 214592 |
| End-to-end compile+run `fib` median ms | 40 | 40 |
| GC workload normal / `LUANC_GCSTRESS=50` median ms | 0 / 280 | 0 / 290 |
| Dynamic 12 chunks cold / warm time (s) | 18.67 / 0.00 | 37.20 / 0.00 |
| Dynamic cold / warm peak RSS KB | 228396 / 7612 | 267876 / 7528 |
| Dynamic chunk cache bytes (24 files each) | 16287 | 16959 |
| Derived cold ms/chunk `(cold-warm)*1000/12` | 1555.83 | 3100.00 |
| Native CLI build time for dynamic probe (s) | 17.08 | 17.41 |

Candidate cold dynamic includes in-process fast-compiler first load/build; warm
is 0.000 s with cache reuse. No arbitrary latency thresholds are applied;
medians/validity and all workloads are in `q13-perf.json/.md`. Dynamic cache
remains smaller than the previous ELF module payload for these 12 chunks; the
candidate's cold dynamic figure is higher on this runner and is reported as
measured, not normalized away.

## Product-engineering independent validation (`q13-product`, job `159727028353`; native job `159727028414`)

All product checks passed on materialized `133a110`:

- **Independent boundary audit** (`quality/product/audit.py`): **23/23 PASS,
  5 low hardening findings** (SEC-009–SEC-013 above): Lua/C manifest traversal
  rejection (`../`, absolute, `.`/`..`, backslash, `//`, duplicates), native
  install/upgrade/orphan/rollback/repair/uninstall user-file preservation,
  process shared 0700 temp dir lifecycle/output bound/status parser.
- **Studio PTY boundary audit** (`quality/product/pty_audit.py`): **3/3 PASS** —
  default clipboard policy emits no OSC 52; `TERMLIB_OSC52=allow` emits exact
  OSC 52 with copied line; Ctrl-Q during a running child exits Studio 0 and
  leaves no live child process.
- **Input parser fuzz** (`quality/product/input_fuzz.lua`): **6/6 PASS** —
  300 random chunked cases/34,742 chunks no errors; 2,000-byte bytewise paste
  exact; 180 KB plain chunk 180,000 events; 256 KB split paste exact; split
  UTF-8/CSI preserved; malformed huge mouse/kitty numbers safe.
- **Toolchain probe** (`quality/product/toolchain_probe.lua`): **7/7 PASS** —
  directory candidate skipped, executable found, missing nil, cross
  triple resolved, host OS/arch and default toolchain spec resolved.
- **TermLib suite:** **771 passed, 0 failed, 0 skipped**.
- **Distribution product smoke** (`tests/dist_product.py`): 38 checks PASS —
  reproducible cross-umask archives, manifests, install with spaces, project
  init/build/run/test/package/relocate, upgrade/repair/orphan/user files,
  tampered-manifest rejection before deletion, uninstall/reinstall.
- **Reference applications** (`tests/reference_apps.py`): 13 PASS + LuaNC
  backend checks SKIP (no `--luanc` binary supplied on this product run; not
  claimed as LuaNC backend evidence).
- **Product budgets** (`tools/check_product_budgets.py --repeat 2`): **45
  passed, 0 failed**; e.g. LuaMake no-op/structural invariants, TermLib
  micro/workloads, Studio startup 0.031 s/idle 0.02 s/RSS 6490 KB,
  distribution termlib 2,414,980 B/503 members, luamake 182,839 B/129 members.
- **Studio E2E** (`tests/studio_e2e.py`): **19/19 checks pass** (PTY
  build/run/diagnostics/LSP completion/symbols/git/clean exit Ctrl-Q).
- **Studio LOVE Native E2E** (`tests/studio_love_e2e.py`): **7/7 checks pass**
  (stub SDK workflow: detection/check/build/package/registry/clean exit).
- **Native distribution** (`sh tools/dist_native_check.sh`, job
  `159727028414`): **passed** — native artifact 54 files reproducible, verify,
  install/repair/upgrade/rollback with user files preserved, relocate,
  C/Lua/package projects, reference projects via `luanc-run`, six PTY apps
  marker/interaction/exit/termios/idle CPU, explicit strict AOT, masked Lua
  interpreters and explicit `LUA` override (exit 99), uninstall to empty.
  This job exercises the product's integration compiler subtree (`79b4cc0`
  lineage), separately from the b9ef892 compiler pin; it is not ecosystem
  acceptance.

## Verdicts (separate, exact scope)

| Dimension | Verdict at pins |
| --- | --- |
| Compiler core semantics (Linux x86-64 focused) | **PASS** for executed Q13 scope — ABI v3, 98 unit tests, differential 40/40 each, dynamic 7/7, cache 19/19, project 2/2, dist 12/12, direct x64 + AArch64/QEMU harness 4/4, L-026 12/12; no full ecosystem acceptance |
| Official suite focused | **errors.lua assertions PASS** (only documented implementation-dependent recursion-depth count normalized, raw preserved); **calls/locals/gc dynamic 3/3 XPASS** at 900 s with runtime env; **constructs L-038 PASS** (11/11, 261.97 s cold/211.02 s warm under 16 MiB, peak RSS 268,436/102,284 KB, 2,041 blobs/4,082 files) |
| Inherited QA-003/QA-035/QA-036 | QA-003 clean 18 runs (not closed); QA-035 coroutine strict/dynamic clean 15/15 each (not closed); **QA-036 calls dynamic 11/15 GC-stress runs time out rc=124 (open)**; findings job red (13/14 checks) |
| Strict AOT | Historical Q9/Q11 rejection **not overturned**; Q13 strict artifact audit/limit checks pass and strict path avoids dynamic close; no full strict conformance campaign |
| Native Dynamic security | **BLOCKED / NOT SECURITY-ACCEPTED by SEC-008** at `b9ef892` (confirmed ASan heap-use-after-free at `lnc_jit_closestate:3779`, both compilers); **SEC-007 is FIXED/VERIFIED** |
| Resource/security hardening | SEC-001 mitigated by 16 MiB default budget (no per-chunk quota/closure RX bound remains); SEC-002 low open; SEC-003 partial low; SEC-005 low open; SEC-006 documented |
| Product-engineering functional (focused Linux x86-64) | **PASS** — suites/distribution/reference/budgets/Studio/PTY/native distribution all green with 5 low hardening findings SEC-009–SEC-013; separate from compiler/ecosystem acceptance |
| Ecosystem / Interop | **Not accepted**; Q11 evidence/pins untouched; static ecosystem audit pass=5 fail=0 info=13, CI hardening open |

## Evidence and limits

- Raw/report evidence: `quality/reports/q13-evidence/` (compiler core/long/
  findings/perf/product/sanitizers) and `quality/reports/q13-security-evidence/`
  (Security audit/sanitizers raw logs and JSON/MD); pins
  `quality/pins/q13.pin`, `quality/pins/q13-security.pin`; reports
  `SECURITY_ASSESSMENT_b9ef892.md`, `SECURITY_FINDINGS.md`,
  `SECURITY_REMEDIATION_REQUEST.md`.
- Linux x86-64 CI only; AArch64 was QEMU emulation of the direct harness
  (no physical ARM64/Android device, no full ARM64 fastlib/dlopen validation).
- No sandbox/authenticity/isolation claim for Native Dynamic; no exploit
  payloads; historical Q9/Q11/Q12 evidence untouched; no merge to `main` or
  release/publication.
- Remaining actions: compiler owner fix SEC-008 and re-run sanitizer gate;
  consider SEC-002 fastlib hash and SEC-003 alignment/count hardening;
  product owner harden SEC-009–SEC-013; ecosystem owner add CI permissions/
  pin actions (SEC-005); QA-003/035/036 stay open until cause/zero-rate proof.
