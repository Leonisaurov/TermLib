# Handoff

## Q13 remediation round (2026-12-24, UTC)

Mission: focused independent validation of standalone LuaNC remediation
candidate `b9ef892` (x86-64 + AArch64 direct backends, LNCJIT1 v3, bounded
cache, binary/lifecycle tests), product-engineering `133a110` on integration
`79b4cc0`, and a permanent Security Lab assessment; preserve Q9/Q11/Q12
pins, evidence and verdicts unchanged.

Pins: compiler `b9ef8926becccf5e8e9d69d3ce7264ff8eb2c55a` (request docs
`a067f4f881982a76f0e9851b8a529e495a0414e8`), product-engineering
`133a110d97256a5e2ebfbedde653c1997c54fa4d`, integration
`79b4cc0f843703625baf041d4576785b3799e7db`, previous `007d5f4`; DYNABI
`luanc-dynamic-6`, runtime `e6489cbde9343099`, header `14a3c3488b6d6ac6`;
pins `quality/pins/q13.pin` and `quality/pins/q13-security.pin`. Final Q13
run `51672185994` (lab `164ede7`), final Security run `51671982172` (lab
`a75b88f`). Owner CI at candidate docs head `a067f4f`: `matrix`
`51660864155` success; `luanc` `51660864209` all Linux jobs incl. ASan+UBSan
success but macOS cancelled (not fully green). Product `133a110` CI green
(`G10 integration` `51659148941`, `matrix` `51659139693`).

### Results and verdicts

- **Q13 core (`q13-core`, success):** ABI/architecture 36 checks/34 pass/2
  notes (DYNABI 6 + signatures + LNCJIT1 v3/72-byte descriptor, x64/AArch64
  modules, W^X, clear_cache, budget, one `no_sanitize("function")` wrapper);
  inventory 98/98; unit tests 98/98; differential gcc/clang 40/40 each;
  dynamic 7/7; cache 19/19; project 2/2; dist 12/12; strict AOT audit pass;
  JIT harness x64 4/4 and AArch64/QEMU 4/4 (23 programs/15 malformed/
  multistate/lifecycle, emulation not physical ARM64/Android); independent
  runtime matrix 18 checks/17 pass/0 fail/1 note (default/budget 0/tiny/mid,
  fallback, cache refusal, corruption, lifecycle GC stress); L-026 12/12.
- **Q13 long (`q13-long`, success):** `errors.lua` 6/6 assertions pass with
  only implementation-dependent stack-depth line normalized (raw preserved;
  PUC 999962 vs LuaNC 9314, 3 lines); official `calls/locals/gc` dynamic
  3 files/3 pass/0 NEW/3 XPASS at 900 s with runtime env; L-038 constructs
  11/11 pass under 900 s and default 16 MiB cache budget — 261.97 s cold /
  211.02 s warm, peak RSS 268,436/102,284 KB, 2,041 LNCJIT1 blobs + 2,041
  hash = 4,082 files, 16,773,120 allocated file bytes ≤ 16,777,216, cleanup
  4,100 files/27,693,056 bytes; official `math.random(0,1)` sweep line
  normalized only specifically with raw outputs preserved (both sampled 0).
- **Q13 perf (`q13-perf`, success):** validity compile/execution/dynamic
  true; candidate strict compile medians 1.66/0.09/0.08/0.08/0.07/0.11 s vs
  prev 2.87/0.09/0.08/0.08/0.07/0.11; dynamic 12 chunks prev cold 18.67 s/
  warm 0.00 s/cache 16,287 B vs cand cold 37.20 s/warm 0.00 s/cache 16,959 B
  (Intel Xeon 6975P-C; exact final artifact numbers in report).
- **Q13 findings (`q13-findings`, failure):** QA-003 clean 18 runs (not
  closed); QA-035 coroutine strict/dynamic 15/15 each clean (not closed);
  QA-036 `calls.lua` dynamic GC-stress **11/15 runs timeout rc=124** (open;
  13/14 checks pass; a clean QA-003/035 does not close intermittent findings).
- **Q13 product (`q13-product`, success):** product suite 771/771; dist
  product 38 checks; reference apps 13 pass + LuaNC SKIP; budgets 45/45;
  Studio E2E 19/19; Studio LOVE Native E2E 7/7; native distribution job
  `q13-product-native` success (54-file artifact, upgrade/rollback,
  relocation, six PTY apps, masked interpreters, uninstall empty). Independent
  boundary audit 23/23 + 5 low findings (SEC-009–SEC-013); PTY clipboard/
  cancellation audit 3/3; input fuzz 6/6; toolchain probe 7/7.
- **Security (final Security run `51671982172`):** audit job **success**
  (ABI 36/34+2 notes; JIT audit 29/24+5 notes; runtime 18/17+1; direct
  33/33+1; fuzz 11/11; resources 12/10+2; product audit 15/15; product
  boundary 23/23+5; native 17/17; ecosystem static pass=5 fail=0 info=13).
  Sanitizer jobs **failure** under clang and gcc solely because of **SEC-008
  still open** at `lnc_jit_closestate` (`luanc_rt.c:3779` read, freed
  `:3773`): cache tests 18/1 fail, fuzz 10/1, JIT audit 22/2, runtime 16/1,
  triage 14/1; raw ASan `heap-use-after-free` stack preserved. **SEC-007 is
  FIXED/VERIFIED at `b9ef892`:** direct-JIT triage exact output/no sanitizer
  under both compilers, sanitized dynamic 7/7, JIT harness 4/4; internal
  fastlib strips `LUANC_CFLAGS` (documented caveat; host/helpers/JIT harness
  sanitized). SEC-001 mitigated by 16 MiB default cache budget (no per-chunk
  quota/closure RX bound remains); SEC-002 open low; SEC-003 partial low;
  SEC-005 open low; SEC-004/006 documented.

### Verdicts / blockers

- Compiler core focused Linux x86-64: **PASS** for executed Q13 scope (not
  full ecosystem acceptance). Strict AOT historical Q9/Q11 rejection not
  overturned; strict audit/artifact checks pass. Native Dynamic security:
  **BLOCKED by SEC-008** (Medium UAF) despite SEC-007 fixed; no sandbox/
  authenticity claim. Product-engineering: focused functional **PASS** with
  five low hardening findings SEC-009–SEC-013 (symlinked prefix directory in
  Lua/C installers/uninstall, stage symlink, C trailing slash/NUL manifest
  parsing; trusted-prefix boundary). Ecosystem/Interop not accepted; Q11
  evidence untouched; SEC-005 CI permissions/action pinning open.
- Evidence: `quality/reports/Q13_FOCUSED_VALIDATION.md`,
  `quality/reports/SECURITY_ASSESSMENT_b9ef892.md`,
  `quality/reports/SECURITY_FINDINGS.md`,
  `quality/reports/SECURITY_REMEDIATION_REQUEST.md`, raw selected evidence
  under `quality/reports/q13-evidence/` and `q13-security-evidence/`.

### Next moves

1. LuaNC owner: fix SEC-008 (`head` dereference after free loop) and add
   sanitized regression (kind-5-only close + mixed 5/6/2); re-run clang+gcc
   ASan/UBSan dynamic/cache/fuzz/JIT-harness/audit/triage. Then address
   SEC-002 fastlib content hash and SEC-003 alignment/count caps; keep owner
   CI fully green (macOS cancellation is not a green checkpoint).
2. Product owner: harden SEC-009–SEC-013 with no-follow/symlink-safe prefix
   handling, trailing-slash/NUL manifest rejection and tests.
3. Ecosystem owner: add top-level `permissions: contents: read` and pin
   actions to SHAs (SEC-005); no release/merge authorization given.
4. QA-036 `calls.lua` dynamic GC-stress timeouts remain open; QA-003/035
   need cause/zero-rate proof; official `calls/locals/gc` normal-dynamic
   XPASS should be reviewed for promotion, not treated as closure of stress
   findings. Any new round requires a new immutable pin and focused dispatch.

## Q12 focused round (2026-12-24, UTC)

Mission: focused independent validation of the standalone LuaNC direct
x86-64/JIT candidate `007d5f4` (pin `quality/pins/q12.pin`) and a separate
Security Lab evaluation (pin `quality/pins/security.pin`); preserve Q9/Q11
historical verdicts, pins and evidence unchanged.

Pins: candidate `feat/lua-native-compiler` `007d5f4` (DYNABI 6, runtime
`a709aa68cb8224ec`, header `a92937fb809c3c75`), previous G12.6 `0fec9bd`,
product baseline `main` `e56c1ec` (provenance only), Q11 integrated history
`eb797c0`/`79b4cc0` untouched. Lab final Q12 run head `f5c2402`
(`51653597309`); Security final run `51651530036` at `71bae5e`.

### Campaigns and result

- **Q12 final run `51653597309`** (`profile=q12`, lab `f5c2402`):
  `q12-core` **success** (ABI 19/19; inventory 98/98; compiler tests 98/98;
  differential gcc/clang 40/40 each; dynamic 5/5; cache/ABI 17/17; project
  2/2; direct backend 33/33 +1 note; L-026 12/12); `q12-long` **success**
  (errors oracle 6/6 with PUC 999962 vs LuaNC 9314 on 3 implementation-only
  lines; L-038 constructs 8/8, cold 336.97 s / warm 95.23 s, 205,198
  LNCJIT1 blobs/410,396 files/602,958,481 bytes, peak RSS 229,552/625,932
  KB); `q12-perf` **success** (validity compile/execution/dynamic all true;
  candidate warm dynamic cache 16,287 bytes vs prev 198,444; cold dominated
  by first-time fastlib build; detailed table in report); `q12-findings`
  **failure** (13/14 checks; QA-003 18 runs 0 fail, QA-035 strict/dynamic
  15/15 each 0 fail, QA-036 `calls.lua` dynamic **15/15 rc=124 timeouts**,
  remains open/not closed); `q12-sanitizers` **failure** (SEC-007/008).
- **Security final run `51651530036`**: audit job `159658514743`
  **success** (ABI 19/19, JIT audit 20 pass/7 notes, direct 33/33+1 note,
  fuzz 11/11, resources 9 pass/2 notes, product 15/15, native 17/17,
  ecosystem pass=5 fail=0 info=13); sanitizer job `159658514326` **failure**
  (SEC-007 direct-JIT `lnc_call:1499` SEGV; SEC-008 `lnc_jit_closestate:3738`
  close UAF affecting fallback/cache-refusal; unsanitized control passes).
- Candidate owner CI at `007d5f4` is **not green**: `luanc` run
  `51641267746` ASan+UBSan job failed (GCC dynamic test timeouts) and macOS
  cancelled; `matrix` run `51641267765` failed Lua 5.5 LuaMake soak
  (`orphan processes: 18586`). No merge to `main`/release; branch cleanup
  untouched.

### Verdicts / status

Q9/Q11 verdicts and evidence are preserved unchanged. Q12 focused evidence:
candidate core semantics **PASS for the executed Linux x86-64 scope** (not
full ecosystem acceptance); errors oracle passes semantic assertions with
documented implementation-dependent stack-depth normalization; QA-003/035
remain open nondeterministic (clean Q12 runs do not close them) and QA-036
remains open with concrete 15/15 dynamic timeouts. **Strict AOT** historical
rejection is not overturned by this focused security round. **Native
Dynamic remains rejected and is security-BLOCKED at `007d5f4` by SEC-007
(High) and SEC-008 (Medium)** plus resource/trust hardening items
SEC-001–003/006; no sandbox claim. Reports:
`reports/Q12_FOCUSED_VALIDATION.md`,
`reports/SECURITY_ASSESSMENT_007d5f4.md`,
`reports/SECURITY_FINDINGS.md`; raw evidence under `reports/q12-evidence/`
and `reports/security-evidence/`.

### Next moves

1. LuaNC owner: fix SEC-007 (direct-JIT sanitizer crash) and SEC-008
   (close-path UAF), then publish a new commit and re-run ASan/UBSan gcc+clang
   dynamic/cache/fuzz/JIT/triage plus dynamic tests under sanitizers; keep
   the `luanc`/`matrix` CI checkpoint green (fix Lua 5.5 soak orphan failure).
2. Keep QA-036 open; investigate `calls.lua` dynamic timeouts at `007d5f4`
   (all 15 Q12 runs stopped at `testing functions and calls` / tail calls).
3. Re-verify SEC-001–003 hardening after any fix; do not weaken tests or
   treat sanitizer skips as acceptance.
4. Cross-platform/macOS/Windows/ARM64 remains owner CI evidence; no
   independent lab execution on this Linux host.
5. Post-run remote state: `feat/lua-native-compiler` advanced to `a067f4f`
   (request for another implementation commit) after the final Q12 run; it
   was not evaluated here. Q12 remains pinned to `007d5f4`; a new explicit
   pin/request is required before any successor evaluation.

## Q11 round (2026-12-24, UTC)

Mission: focused independent validation of the integrated DYNABI 6 + Interop
product at the final code commit `eb797c0` (requested in the integration
branch's `docs/Q11_INTEROP_REQUEST.md`); preserve Q9 unchanged.

Pins: product/LuaNC/Interop `eb797c0` (`integration/g10-luanc`; docs head
`ad5f204`), lab `feat/quality-lab` `ebbf958`, `quality/pins/q11.pin`.
Identity: **DYNABI 6** (`luanc-dynamic-6`), integrated runtime
`e15efcb726b4e995`, header `ce4f032c1d64eb6c` (standalone LuaNC `9ba5959`:
`f68ff7301de03aae` / `b9d2b8cb53836bab`).

### Campaigns and result

- **Q11 focused run 51597901696** (lab `ebbf958`, product `eb797c0`):
  completed **success**, all four jobs success — core (ABI, compiler,
  corpus, official subset, Interop, QA-020), sanitizers (ASan/UBSan
  Interop with and without GC stress 50, multistate, focused official),
  Studio QA-021, distribution (reproducible archives + native distribution).
- **LÖVE Native run 51597911609** (`profile=love`, `interop_ref=eb797c0`):
  job `LOVE Native ...` **success** — authentic engine, L1, L2, L3, video,
  joystick, native audits and portable package run from its own directory.
- Raw evidence: `reports/q11-evidence/` (checkpoints, logs, JSON/MD,
  statuses, provenance, LÖVE logs); report:
  `reports/Q11_FOCUSED_VALIDATION.md`.

### What the round established

- **QA-020 corrected in the lab**: product contract 4 modalities 22/22,
  independent launcher probe passes default with `env -u LUA` and interpreter
  shims masked; explicit `LUA=lua5.4` override still invokes the requested
  interpreter (exit 99). Q9 failure was the lab job's exported `LUA=lua5.4`
  inherited by the old probe.
- **QA-021 corrected in the lab**: `lua-language-server 3.19.4` verified on
  PATH in its own earlier step; Studio E2E passes 3/3 with 19/19 checks
  each (completion dialog/insertion included). Q9 failure was
  `GITHUB_PATH` appended in the same step that ran the E2E.
- **QA-033 and QA-034 revalidated with executed evidence**: ASan/UBSan
  Interop 25/25 (also with GC stress 50) includes lume with no error;
  LÖVE build script is mode `100755`/invoked via bash and the independent
  LÖVE run passes.
- **Core results**: TermLib 752/752; compiler tests 100/100; differential
  gcc/clang 40/40 each; dynamic 5/5; cache/ABI 17/17; LuaMake contract
  14/14; Interop gcc/clang 25/25 each; install 8/8; audit pass; official
  focused strict/dynamic 5 files each: 3 pass (coroutine XPASS), 2 known
  (`errors:46`, `gc:122`), 0 NEW; corpus strict 100 checks (92 ok, 0 new,
  8 known, 4 fixed), dynamic 8 checks (7 ok, 0 new, 1 known); inherited
  findings 60 checks (57 pass, 3 XPASS QA-003, 0 new).
- **Distribution**: archives reproducible across two builds; TermLib 395
  files `41fa3118...`, LuaMake 76 files `9c573300...` (match `eb797c0`
  hashes); native distribution check ok (uninstall removed 52 files).
- **Sanitizers**: Interop clang ASan+UBSan 25/25; GC-stress 25/25;
  multistate 2/2; focused official `coroutine`/`closure`/`errors`: 2 pass
  (coroutine XPASS), 1 known (`errors:46`), 0 NEW, no sanitizer error.
- **LÖVE**: single L3 pass, L1/L2/video/joystick/package all pass;
  `LOVE_NATIVE_STRESS=0` (100-run L3 stress is owner CI, not re-executed by
  this lab profile).
- **Not changed**: QA-003 remains nondeterministic; QA-035/036 are not
  closed; `errors:46`/`gc:122` remain unresolved LuaNC conformance gaps;
  Strict LuaNC AOT and Native Dynamic stay REJECT.

### Verdicts / status

Q9 historical verdicts at product `2c4f2f8` (DYNABI 4) are preserved
unchanged. Q11 is a focused pass at `eb797c0` for its executed scope on
Linux x86-64: QA-020/021/033/034 corrected with executed evidence; Interop
SDK and LÖVE Native fronts independently exercised on Linux x86-64 (LÖVE
remains experimental/opt-in; cross-platform CI is owner evidence, not lab
evidence). No ecosystem acceptance is declared and no Q10 campaign is
opened. Nothing merged to `main`; nothing released.

### Next moves

1. Integration front: record Q11 evidence/run IDs in `docs/Q11_INTEROP_REQUEST.md`,
   `G14_STATE.md`, `HANDOFF_G14.md`, `INTEGRATION_LEDGER.md` and
   `RELEASE_READINESS_G14.md`, keeping Q9 historical and marking Q11 as
   focused Linux evidence.
2. Remaining open items: QA-003, QA-035, QA-036 and LuaNC official gaps
   (`errors:46`, `gc:122`); macOS/Windows/ARM64 independent lab execution is
   not available on this Linux lab; Android physical/LÖVE Android remains a
   separate front.
3. Any future round needs a concrete trigger and a new pin; do not re-run
   Q9 or treat CI green as independent acceptance.

## Q9 round (2026-12-23, UTC)

Mission: accept the new integrated candidate G14 and check whether the ecosystem converges. **The Q9 report and verdicts are at the top of `ACCEPTANCE.md`**; Q8 below it is historical.

Pins: product G14 `2c4f2f8` (own CI green), integrated LuaNC `ab920b2` (G11 checkpoint, **DYNABI 4**), independent LuaNC `b29a86f` (DYNABI 5; its `luanc` run 51435304513 completed red, `matrix` 51435304769 green), Interop recorded at the last green `9e300d8` (`610c40a` has red CI). The product's compiler subtree is the merge `d560842` = `ab920b2` + 3 integration patches, not `ab920b2` byte for byte; the official suite runs the materialized `ab920b2` tree, the product-harness PTY and buildbench run the product subtree.

### Campaigns (all in GitHub Actions)

- **g11** 51442144114 at G14: contract modalities, native distribution, Studio E2E (3 attempts), terminals, soaks, integrated corpus, product-harness PTY apps. Gate rejected (3 blocking): `official-standard.json: 4 NEW`, `g11-native-contract`, `g11-studio-e2e`.
- **deep** 51447124846 at the integrated pins: official suite both modes, PTY, cache/ABI, audits. Gate rejected (4 blocking): `official-standard` 4 NEW, `official-all-strict` 5 NEW, `official-all-dynamic` 7 NEW, `luanc-pty-studio` (old harness).
- **buildbench** 51448539744: build tool and compiler cache on the product tree (the compiler measured is the product's own `compiler/` subtree; `pin.luanc` is empty because no separate LuaNC tree is materialized).
- **ASan cstack** 51447125010: the runner shut down with a signal while `cstack` ran; no cstack test result at `ab920b2` (cause not established: run-away vs. external stop/cancel).

### What the round established

- **G14 conventional product accepted**: TermLib suite green (`730 passed, 0 failed, 0 skipped`); inherited findings 60 checks (57 pass, 3 XPASS); LuaMake audit green; native distribution install/relocate/upgrade/uninstall green; six apps PTY green (product harness); terminals and soaks green; PTY audit 12/12, native audit 17/17, security 15/15. The g11 PTY artifact's `pin.product` is the lab commit `95b15f8` (old `pty_audit.py` wrote `GITHUB_SHA`); the run's pins are in `q9-evidence/provenance-51442144114.json`, and the script now records product/LuaNC pins from `.quality-ref`.
- **QA-020 persists**: the launcher probe invokes an interpreter (exit 99) even with the four modalities 22/22.
- **QA-021 persists**: Studio E2E fails 3/3 (`completion dialog opened`).
- **QA-026 not reproduced** with G14's harness (Studio starts; the marker is now the Files panel); the old harness still fails at `ab920b2`.
- **Official suite at the integrated compiler**: strict 9 PASS (0 XPASS) + 5 SKIP + 11 KNOWN + 5 NEW + 2 EXCLUDED; dynamic 15 PASS (2 XPASS) + 5 SKIP + 3 KNOWN + 7 NEW + 2 EXCLUDED. The suite ran the materialized `ab920b2` tree, not the product's patched compiler subtree. `cstack` produced no test result (runner shutdown signal).
- **DYNABI**: the product is DYNABI 4 and internally coherent (emit and runtime agree; cache key and rejection); DYNABI 5 is only on the independent branch. Dynamic cache/ABI tests pass.
- **Integrated cache**: the compiler's object cache gives 15.6x (`hello`) and 13.7x (`studio`) warm, with C invocations 36/75 -> 1; the measured build-tool target `termlib` is pure Lua (0.03 s, 0 C invocations). G14 does link native targets elsewhere, so tool and compiler are reported separately.
- **Interop**: not evaluated (red CI).

### Verdicts (short)

TermLib APROBAR; LuaMake APROBAR; Studio APROBAR CON CONDICIONES (QA-021); native launcher RECHAZAR (QA-020); TermLib Native APROBAR; LuaNC AOT strict RECHAZAR; Native Dynamic RECHAZAR; Interop SDK NO VERIFICADO; LOVE Native RECHAZAR as experimental. Conventional alpha APROBAR CON CONDICIONES; integrated ecosystem RECHAZAR.

### Next moves

1. LuaNC owner: `cstack` at `ab920b2` ends without a test result (runner receives a shutdown signal; cause not established); `coroutine:307` fails at `ab920b2` but passes at `8c9ed1e`.
2. Product owner: the launcher probe (QA-020); Studio owner: QA-021.
3. Interop owner: a green mandatory CI checkpoint reopens the interop evaluation.
4. The independent LuaNC branch (`b29a86f`) needs a consolidated checkpoint before a G12 differential campaign.

## Q8 round (2026-12-23, UTC)

Mission: verify LuaNC G11's progress, revalidate the pending findings and decide whether the compiler can leave its rejected verdict. **The Q8 report and verdicts are at the top of `ACCEPTANCE.md`**; Q7 below it is historical.

Pins: LuaNC G11 `8c9ed1e` (its own `luanc` run 51379916800 is red only for cancelled macOS - a platform the lab cannot verify; the last fully green checkpoint is `ab920b2`, run 51310743211, and there is **no code identity** between them), product `dede078` (unchanged - no product campaign repeated), Interop recorded at `9e300d8` (the candidate `e2a904b` has red mandatory CI: `matrix` 51398845325 failed).

### Campaigns (all in GitHub Actions)

- **deep/all** 51402348472 at G11: official suite both modes, fuzz, benchmarks, six apps, Xmake, Native Dynamic cache/ABI. Gate rejected: `official-standard` 3 NEW, 5 NEW strict, 7 NEW dynamic, `luanc-pty-studio`.
- **asan** 51402411535 on official `coroutine`, `calls`, `pm`, `nextvar`: no sanitizer error (2 XPASS).
- **bench A/B/C** 51403391100: G8, G10 and G11 in one job, cold/warm/no-cache/incremental.

### What the round established

- **Official suite**: strict 10 PASS (3 XPASS) + 5 SKIP + 11 KNOWN + 5 NEW; dynamic 16 PASS (5 XPASS) + 5 SKIP + 3 KNOWN + 7 NEW (1 excluded each). 10 files fully pass in both modes (`api`, `bwcoercion`, `closure`, `code`, `coroutine`, `gengc`, `nextvar`, `tpack`, `tracegc`, `vararg`).
- **QA-023 corrected** with executed evidence (`closure` passes both modes, XPASS); **QA-032 confirmed by execution** (`nextvar` passes; promoted to mandatory).
- **QA-035/036 not closed**: intermittent; `coroutine` passes both modes and ASan, `calls` is a dynamic TIMEOUT. **QA-003 not closed**: the 50x run is green and the corpus passes, but it flipped at G9.
- **QA-026 still fails** (Studio native PTY, start text never rendered); the other five apps pass.
- **QA-031**: UBSan clean again, executed confirmation still partial (`pm` stops at `:211`).
- **Native Dynamic/ABI**: DYNABI 5, the dynamic cache tests pass, artifact audit 17/17, dynamic corpus 0 NEW.
- **Performance** (A/B/C, one runner): at G11 the object cache cuts a warm compile from 1.71 s to 0.12 s at O1 (14x; RSS 73.8 -> 11.5 MB) and an incremental rebuild costs 0.13 s; G8/G10 have no cache reuse (0 cache files, warm = cold). The cold gap is **not** reduced: G11 is 18-25% slower than G8 and slower than G10 at every level. The owner's `01_values` claim (cold 1679 / warm 152 / no-cache 1564 ms) is reproduced in direction at G11 (1570 / 110 / 1480 ms; the warm value differs by -28%).
- **Interop**: not evaluated (no green checkpoint).

### Verdicts (short)

TermLib conventional APROBAR; LuaMake conventional APROBAR; Studio APROBAR CON CONDICIONES (QA-021); native launcher RECHAZAR (QA-020); TermLib Native distribution APROBAR; LuaNC experimental RECHAZAR (cannot leave the state); Interop SDK NO VERIFICADO this round; LOVE Native RECHAZAR as experimental. Conventional alpha APROBAR CON CONDICIONES; ecosystem RECHAZAR.

### Next moves

1. LuaNC owner: triage the NEW official results (mostly deeper signatures; `math`/`sort` dynamic are nondeterministic-text differences), close QA-026, and keep hunting QA-035/036 with GC-stress or valgrind of `coroutine`/`calls`; `calls`/`locals` dynamic timeouts need a measurement of the per-chunk compile cost.
2. Product owner: the launcher probe (QA-020); Studio owner: QA-021 timing.
3. Interop owner: publish a green mandatory CI checkpoint; then the interop campaign and QA-033/034 re-execution run.

## Q7 round (2026-12-22, UTC)

Mission: verify LuaNC G10's fixes independently and update the verdicts of components with new consolidated candidates. **The Q7 report and verdicts are at the top of `ACCEPTANCE.md`**; Q6 below it is historical.

Pins: LuaNC G10 `44af33c` (documentation over `3e482c5`, whose `luanc` run 51235301197 is green; its own `luanc` was cancelled, so it is pinned by code identity), product `dede078` (unchanged - no product campaign repeated), Interop recorded at `9e300d8` (the tip `ed0cfbe` is red).

### Campaigns (all in GitHub Actions)

- **deep** 51243955030 at G10: official suite both modes, fuzz, benchmarks, six apps, Xmake. Gate rejected: `official-standard` 4 NEW, 6 NEW strict, 10 NEW dynamic, `luanc-pty-studio`.
- **asan** 51243970396 on official `coroutine` and `calls`: no crash (known `:238` / `:80`).
- **bench A/B** 51248876549: G8 and G10 measured in one job on the same machine.

### What the round established

- **tpack passes in both modes** (XPASS, promoted); dynamic `utf8` passes; dynamic full passes 9 -> 11.
- **No crashes** in this campaign (G9 had `coroutine` in both modes and `calls` in dynamic); QA-035/036 are intermittent and **not closed**.
- **QA-031/032**: fixed in the source and no longer reported by UBSan; QA-031's exact path is not re-executed (`pm` stops at `:211`).
- **Still open**: QA-026 (Studio PTY), QA-023 (closure timeout), QA-003 (50x green, corpus flips).
- **Performance**: on the same machine G10 compiles the corpus 16-17% slower with 7% more peak RSS and 17-24% larger artifacts; the owner's 4.3x / -24% / -50% claims are not reproduced by the lab's end-to-end instrument (the stage claim is not measurable with it).

### Verdicts (short)

TermLib conventional APROBAR; LuaMake conventional APROBAR; Studio APROBAR CON CONDICIONES (QA-021); native launcher RECHAZAR (QA-020); TermLib Native distribution APROBAR; LuaNC experimental RECHAZAR (cannot leave the state); Interop SDK NO VERIFICADO this round; LOVE Native RECHAZAR as experimental. Conventional alpha APROBAR CON CONDICIONES; ecosystem RECHAZAR.

### Next moves

1. LuaNC owner: close QA-026 and QA-023; keep hunting QA-035/036 (GC-stress or valgrind of `coroutine`/`calls`); confirm QA-031's pattern path executes clean.
2. Product owner: the launcher probe (QA-020); Studio owner: QA-021 timing.
3. Interop owner: publish a green mandatory CI checkpoint; then the full interop/LOVE campaign runs and QA-033/034 are re-executed.

## Q6 round (2026-12-22, UTC)

Mission: evaluate the new consolidated candidates (G13 `dede078`, LuaNC G9
`592640c`, Interop `249a03a`), confirm the pending findings and update the
independent verdicts. **The Q6 report and verdicts are at the top of
`ACCEPTANCE.md`**; Q5 below it is historical.

Pins: product `dede078`, LuaNC `592640c`, Interop recorded as `9e300d8` (the tip
`249a03a` is red, so no interop campaign ran). `592640c` is pinned by code
identity (docs-only over the green `57b5bb5`): its own `luanc` run was
cancelled, and `matrix` 51000412526 is green.

### Campaigns (all in GitHub Actions)

- **deep** 51002685106: official suite both modes, fuzz (800 valid + 200
  invalid runs, 0 failed), benchmarks, six native apps, Xmake differential.
  Gate rejected: 4 NEW in the official sample, 5 NEW full strict, 7 NEW full
  dynamic, `luanc-pty-studio`.
- **g11** 51002739077 at `dede078`: four contract modalities 22/22, native
  distribution, terminals and soaks pass; launcher probe FAIL (QA-020), Studio
  E2E 3/3 FAIL (QA-021).
- **love** 51005954417 at Interop `249a03a`: L1/L2 pass, L3 fails (the owner
  fails L3 too). The old L1 "Untitled" failure no longer reproduces; the cause
  is not isolated (consistent with the LOVE build-path fixes).
- **asan** 51008222593 on official `coroutine`: no crash reproduced under ASan
  (the known `:238` failure instead).

### What the round established

- **Corrected with executed evidence**: QA-029 (no utf8 crash), QA-025
  (`dyn_06_references` passes). Dynamic `goto`/`pm` now pass (XPASS, promoted).
- **Still present**: QA-031/032 (UBSan at G9), QA-026 (Studio PTY), QA-023
  (closure timeout), QA-003 (50x green but the corpus flips: nondeterministic),
  QA-020 (launcher) and QA-021 (Studio popup in the g11 job).
- **New critical findings**: QA-035 (`coroutine.lua` segfault in both modes) and
  QA-036 (`calls.lua` segfault in dynamic); the sites are not named yet.
- **Interop**: QA-034 fixed statically at `249a03a`, QA-033 green in the owner's
  ASan job; no green checkpoint, so nothing is re-executed by the lab.

### Verdicts (short)

TermLib conventional APROBAR; LuaMake conventional APROBAR; Studio APROBAR CON
CONDICIONES (QA-021); native launcher RECHAZAR (QA-020); TermLib Native
distribution APROBAR; LuaNC experimental RECHAZAR (crashes first); Interop SDK
NO VERIFICADO this round; LOVE Native RECHAZAR as experimental. The ecosystem
as a whole is RECHAZADO today.

### Next moves

1. LuaNC owner: reproduce and fix QA-035/036 (GC-stress or valgrind runs of the
   two official files), QA-031/032, QA-026 and QA-023; then a green checkpoint
   is revalidated and the official baselines re-triaged.
2. Product owner: fix the launcher probe (QA-020); Studio owner: confirm
   QA-021's timing.
3. Interop owner: a green checkpoint reopens the interop campaign (SDK, LÖVE L1-L4,
   threads and channels, LuaMake LOVE walkthrough) and the lab re-execution of
   QA-033/034.

## Q5 round (2026-12-22, UTC)

Mission: resolve the remaining uncertainties with focused tests and prepare the
definitive acceptance of the conventional alpha candidate. **The Q5 report and
verdicts are at the top of `ACCEPTANCE.md`**; the Q4 report below it is
historical.

Pins unchanged from Q4: product `53d9671`, LuaNC `ff212b4`, Interop `9e300d8`
(the interop campaign's pin; the standard/g11/deep pin files still name
`8629874`, recorded in their provenance - no interop test runs there).
Neither agent tip is a checkpoint at Q5.0: LuaNC `3f243c7` has its own CI red
(native differential, sanitizer `12_closures`, macOS, cross aarch64) and Interop
`f618c79` too (QA-033 ASan heap-use-after-free; QA-034 `love_native_build.sh`
without the executable bit). `REVISIONS.md` records the reconciliation.

### What the round established

- **QA-021 is context-dependent, not a Studio defect**: the g11 job fails the
  completion-popup assertion 3/3, a minimal job that mirrors the owner's matrix
  job passes 3/3 (run 50987795827) at the same commit. Documented limitation;
  the regression test stays. The exact interfering factor is not identified.
- **QA-020 not revalidated**: no launcher fix is published at `53d9671`.
- **QA-029 / QA-025 static fixes exist at the LuaNC tip** (`6c3e376`) but are
  not accepted without executed evidence at a consolidated checkpoint;
  QA-031/032 are still present there.
- **QA-033** (heap-use-after-free in the table hash path under lume) and
  **QA-034** (missing exec bit) registered from the Interop tip's own CI.
- **LOVE Native**: still not executable in the lab; the cause is not
  attributed; I5 is not consolidated.

### Verdicts (short)

Conventional alpha (TermLib + LuaMake + Studio): APROBAR CON CONDICIONES
(QA-021 documented in the release notes and confirmed by the Studio owner).
LuaNC experimental, the native launcher and LOVE Native are not approved and
stay out of the claim; the Interop SDK is approved in its own scope.

## Q4 round (2026-12-22, UTC)

Mission: revalidate the latest consolidated checkpoints and decide whether a
first alpha candidate exists. **The Q4 report and verdicts are at the top of
`ACCEPTANCE.md`**; the pins are `pins/<profile>.pin`.

Pins: product `53d9671` (G13 successor), LuaNC `ff212b4` (G8 checkpoint,
DYNABI 4), Interop `9e300d8` (first fully green `luanc-interop` checkpoint; the
mission named `8629874`, whose interop run was cancelled - the standard, g11 and
deep campaigns of the round ran with `8629874`, as their provenance records).

### What the round established

- **Corrected with an executed regression**: QA-028 (`84fa711`, promoted to
  mandatory) and QA-030 (the distribution test was deleting a live runtime
  file; the identity check was right).
- **QA-020 partial**: the four contract modalities pass 22/22 with interpreters
  masked (`ab492ba`); the launcher probe of a binary target still invokes an
  interpreter.
- **QA-021 INCIERTO**: three synchronized attempts fail only the completion
  popup header assertion, while the completion inserts text and the product's
  matrix and 10x jobs are green at the same commit.
- **Still open**: QA-029 (critical `utf8` stack smash in both official modes),
  QA-025, QA-026 (native Studio PTY), QA-023 (`closure` timeout), QA-003
  (intermittent: 50x green again, another run red).
- **Official suite** (strict / dynamic): 6 / 7 of 32 files complete, 5 / 5
  SKIP, 19 / 18 known, 1 / 1 NEW (`utf8` in both).
- **Interop SDK**: green at `9e300d8`; **LOVE Native**: the lab cannot execute
  L1 (the game never starts; window stays "Untitled") even where the owner's
  job is green - a harness-side difference, not attributed.

### Verdicts (short)

Conventional alpha (TermLib + LuaMake + Studio): APROBAR CON CONDICIONES
(QA-021). LuaMake native launcher: RECHAZAR (QA-020). Native distribution:
APROBAR. LuaNC experimental: RECHAZAR (QA-029 first). Interop SDK: APROBAR.
LOVE Native: no aprobado como experimental.

## Q3 round (2026-12-22)

Mission: reproducible acceptance of the future integrated alpha candidate, per
component. **The report and verdicts are in `ACCEPTANCE.md`**; the official
matrix is `reports/OFFICIAL_MATRIX.md`; the pins are `pins/<profile>.pin`.

Pinned candidate of this round: product `f2c28b7` (G13), LuaNC `b712999`
(exploratory: no post-G7 green `luanc` CI), Interop `83f0636` (I4).

### What the round established

- **Corrected with an executed regression**: QA-004, QA-007, QA-022, QA-027
  (LuaNC `b712999`) and QA-019 (product `f2c28b7`). Promoted to mandatory
  (removed from the XFAIL baselines).
- **New findings**: QA-028 (`ipairs` ignores `__index`), **QA-029** (critical:
  official `utf8.lua` aborts with a stack smash at `b712999`), QA-030
  (relocated native distribution refuses its own modules at `f2c28b7`).
- **Re-confirmed at the pins**: QA-020 (masked contract: missing
  `luanc_rt.h`, launcher probe 127), QA-023, QA-025, QA-026, QA-003
  (intermittent: 150/150 in one campaign, failures in another).
- **QA-021 partial**: with the pinned commit as a git checkout and clangd,
  only `completion dialog opened` still fails; diagnostics and everything
  else pass; the product's own 10x job is green, so it is INCIERTO.
- **Official suite at the pin** (strict / dynamic): 6 / 7 complete, 5 / 5
  SKIP, 19 / 9 known, 1 / 10 new (strict new: the utf8 crash; dynamic new
  triaged into `oracle/baseline-dynamic.txt`). Strict has 3 files at the AOT
  contract boundary, 1 timeout; dynamic has 3 timeouts.
- **Interop SDK**: 19/19 suite, artifact audit, 94/94 compiler suite - green.
- **LOVE Native**: the authentic engine builds and opens a window, but L1
  never reached the game's load; `quality-interop-5` repeats it.

### Verdicts (short)

TermLib conventional: APROBAR CON CONDICIONES. LuaMake conventional: APROBAR.
LuaMake native contract and TermLib Native: RECHAZAR. LuaNC experimental:
RECHAZAR. Interop SDK: APROBAR. LOVE Native: RECHAZAR como experimental (el
laboratorio no pudo ejecutarlo en dos intentos; el CI del propietario es la
única evidencia verde).

## Where this lives

- Repository: `Leonisaurov/TermLib`, branch `feat/quality-lab`, worktree
  `../TermLib-quality`, pull request #2.
- Everything is under `quality/`; product trees are read through materialized
  snapshots (`quality/scripts/setup.sh REF DIR`), never another agent's
  working tree.
- **No compile on the developer host**: `quality.yml` in GitHub Actions is the
  only executor (`quality/AGENTS.md`).

## What this round added

- **Acceptance gate** (`quality/scripts/gate.lua`, blocking): reads only this
  run's reports and `record.sh` statuses. Missing report = failure, NEW
  corpus/repro/official = failure, audit/PTY FAIL = failure, fuzz
  crash/sanitizer = failure. XPASS and exploratory diffs are listed for
  triage. `quick`/`standard`/`deep` are separated from exploratory campaigns.
- **Provenance** (`quality/scripts/provenance.lua`): lab, TermLib, LuaNC and
  Interop commits, platform, configuration and tool versions, written before
  the tests and repeated in the run summary.
- **Exact product selection**: the product tree is always materialized and
  every product-dependent test uses `PRODUCT_ROOT` (TermLib suite,
  `bin/luamake`, PTY audit); LuaNC tests use `LUANC_ROOT`.
- **Baselines with cause signatures** (`module:debug`, `c-runtime`,
  `signal 6`, `fail:calls:21`): a different cause under the same status is
  NEW. No level wildcards.
- **Profiles**: `quick` (PR), `standard` (push), `deep` (`quality-deep-*`),
  `all` (`quality-all-*`), `g11` (`quality-g11-*`), `interop`
  (`quality-interop-*`).
- **Native Dynamic corpus** (8 programs) and **PTY audit** of the apps.
- **`lab.exec` pipeline fix**: `< /dev/null` no longer clobbers the stdin of a
  pipeline's last command.

## Campaign evidence

| Campaign | Run | Revision | Result |
| --- | --- | --- | --- |
| standard | 50899617358 | LuaNC `e0860e2` | gate PASS: 0 NEW everywhere |
| interop | 50899681408 | Interop `8082131`, LuaNC `7d9201a` | gate PASS: SDK suite, artifact audit, no-regression suite |
| g11 (twice) | 50888323359, 50894133684 | product `5158159` | gate REJECTS: QA-019, QA-020, QA-021 |
| all | 50908284891 | LuaNC `b88f697` | full official suite ran (32 files: 6 pass, 5 skip, 16 known, 4 newly reachable, `heavy` EXCLUDED); fuzz 200/0 valid and 50/0 invalid; benchmarks valid; Studio PTY failed (QA-026) |

## Findings (Q2 status, historical)

`reports/FINDINGS.md`: the registry, now 30 entries. Q3 status at the pin is in
`ACCEPTANCE.md`; the Q2 snapshot at LuaNC `e0860e2` was:

- Corrected: QA-001, 002, 005, 006, 008, 009, 010, 011, 012, 014, 015, 016,
  017, 018 (at `e0860e2`), plus QA-013 and QA-024 at a later tip
  (run 50918842467, promoted to mandatory).
- Pending in LuaNC: QA-004 (ephemeron), QA-007 (`io.lines`), QA-022 (`__eq`),
  QA-023 (`closure.lua` timeout), QA-025 (Native Dynamic scope leak), QA-026
  (native Studio startup).
- Nondeterministic: QA-003.
- Product side: QA-019 (G12 resolver), QA-020 (masked contract modality),
  QA-021 (Studio dialogs).

## Recommendation (Q2.7, historical - superseded by the Q3 verdicts)

- **REJECT the integrated candidate `5019548`** (and any successor with the
  same failures) until QA-020 and QA-021 are resolved. QA-019 was fixed.
- **LuaNC branch**: accepted no longer blocks on compilation (QA-018 fixed),
  but remains **conditional** on QA-004/007/022/023/025/026/027.
- **Quality lab itself**: accepted - quick, standard and interop profiles pass
  their gate; g11/deep reject for the product reasons above.
- The last standard run at `b4e8289` was red only because the LuaNC tip moved
  again: the four corpus and seven official NEW results were all *progressions*
  (later failing lines, fixed `__eq`), triaged into the baselines, and
  `le.fallback` became QA-027. No regression was observed.

## Not verified

- LOVE Native L1/L2 in the lab: the authentic engine builds and a window
  opens, but the game never reached `love.load`; the Interop owner's CI is the
  only green record and `quality-interop-5` repeats the attempt.
- Cross-platform (ARM64, Bionic, Windows, macOS): the product's `matrix.yml`
  and the Interop workflow only; the lab runs Linux x86-64.
- Visual parity of the applications; `heavy.lua` (resource-limit file,
  excluded on purpose, exit 143 in an earlier attempt).

## How to resume

```sh
gh run list --workflow quality.yml
# a new round: update the pins, commit, then tag the campaign at that commit
#   quality/pins/<profile>.pin  ->  PRODUCT_REF / LUANC_REF / INTEROP_REF
git tag quality-g11-6 && git push origin quality-g11-6     # product campaign
git tag quality-all-6 && git push origin quality-all-6     # full official, both modes
git tag quality-interop-6 && git push origin quality-interop-6  # SDK + LOVE job
```

Locally (no builds): read `reports/`, edit, syntax-check with
`lua5.4 -e "assert(loadfile('quality/...'))"`, commit.
