# Security assessment — standalone LuaNC `007d5f4` (Q12 Security Lab)

Date: 2026-12-24. Independent Quality Lab Security Lab assessment, separate
from semantic conformance and performance. Historical Q9/Q11 verdicts,
evidence and pins are preserved unchanged; this is focused evidence for the
standalone candidate `007d5f4` (DYNABI 6, runtime `a709aa68cb8224ec`, header
`a92937fb809c3c75`), with Q11 integration `79b4cc0`/`eb797c0` used only for
the Interop/ecosystem static review. No exploit payloads or external-system
tests are included.

## Executed security campaigns

| Campaign | Lab head | Executed job / artifact | Result |
| --- | --- | --- | --- |
| Initial Security Lab audit (`profile=security`, run `51649463525`) | `3053a36` | job `159651525860`, artifact `security-audit-51649463525` | failed only on lab fuzz completion parser; all substantive checks passed |
| Initial sanitizer job (run `51649463525`) | `3053a36` | job `159651526319`, artifact `security-sanitizers-51649463525` | failed — SEC-007 / SEC-008; triage probe had a lab `return` bug so only compile checks ran |
| Final clean Security Lab audit (run `51651530036`) | `71bae5e` | job `159658514743`, artifact `security-audit-51651530036` | **SUCCESS** — all eight recorded security checks pass |
| Final clean sanitizer job (run `51651530036`) | `71bae5e` | job `159658514326`, artifact `security-sanitizers-51651530036` | **FAILURE — blocked by SEC-007 / SEC-008**, with direct-JIT/fallback/control/perm triage recorded |

At the initial Security Lab audit job, every recorded check passed except
the lab's own fuzz completion parser (it looked for `done 60` with a space
while Lua `print` separates fields with tabs). The parser was corrected in
lab commit `88378d4`; the executed fuzz runs actually completed with zero
errors (`source: 60 cases, compiled 7, rejected 53, errors 0; binary: 80
cases, compiled 9, rejected 71, errors 0`), and the final clean security
dispatch records the corrected gate. This was a lab harness bug, not a
candidate security failure.

### Audit job checks

| Check | Result |
| --- | --- |
| Security ABI/DYNABI/signature and direct-backend identity (`security-abi`) | **19/19 PASS** |
| JIT memory-policy audit (`security-jit-audit`) | **20 checks PASS, 0 fail, 7 notes** — static W^X/mprotect checks, no RWX `/proc/self/maps`, anonymous RX mapping appears/GC releases, world-writable/symlink cache refusal, insecure fastlib dir refusal, corrupt cache rebuild, strict artifact independence |
| Independent direct backend (`security-direct-backend`) | **33/33 PASS, 1 note** — semantic PUC differential, direct vs C fallback (`LUANC_JIT=0`), LNCJIT1 vs ELF cache, invocations, strace no-child-exec and RX mprotect, cache corruption/flag/identity invalidation, strict boundaries, separate-unit link/run; integration-only two-state API not claimed |
| Bounded malformed-input fuzz (`security-fuzz`) | **11/11 PASS after lab parser fix** — deterministic seed `20261224`; source 60 mutations (compiled 7, rejected 53, errors 0); binary 80 mutations (compiled 9, rejected 71, errors 0); cache metadata mutations handled safely; no crash/hang observed in unsanitized run |
| Resource probe (`security-resources`) | **11 checks: 9 pass, 0 fail, 2 notes** — 64 unique chunks: cache 128 files/86,903 bytes, FDs bounded 6→6, RX mappings released after GC; retaining 16 closures held 65,536 bytes of RX mappings; stack overflow catchable; cleanup removed 128 files/86,903 bytes |
| Product/security dynamic audit (`security-product-audit`) | **15/15 PASS** — private cache 700, world-writable/symlink refusal, corrupt cache rejection, concurrent cold insertion, CLI secret non-echo |
| Native audit (`security-native-audit`) | **17/17 PASS** — strict/dynamic artifact/dependency/symbol checks under gcc/clang |
| Ecosystem/Interop/CI static audit (`security-ecosystem`) | **pass=5 fail=0 info=13** — Interop SDK markers, ABI/runtime signature checks, private cache checks, SDK API locked; CI permissions/action-pinning and trust-boundary notes |

### Sanitizer / memory-safety result — blocking finding

Under clang ASan+UBSan at `-O0` (`CC=clang`,
`LUANC_CFLAGS="-fsanitize=address,undefined -fno-omit-frame-pointer -g -O0"`,
`ASAN_OPTIONS=detect_leaks=0:abort_on_error=1`), Native Dynamic fails:

- `quality/security/fuzz_binary.lua` seed LNCBIN1 run and cache metadata
  mutations crash with ASan `SEGV` at `lnc_call`
  (`compiler/src/luanc/backend/c/runtime/luanc_rt.c:1499`).
- `compiler/tests/run_dynamic_tests.lua` fails `dynamic output` at line 2
  with ASan `SEGV on unknown address`, `#0 lnc_call ... luanc_rt.c:1499:11`
  called from generated `lnc_fn0` (`gen.c:244`) and `lnc_callmain`;
  subsequent warm/cache/module-memory checks crash/fail the same way.
- `compiler/tests/run_dynamic_cache_tests.lua` crashes on the cold run and
  all dependent cache checks.
- `quality/security/jit_audit.lua` under sanitizers crashes in its maps
  probe at the same `lnc_call:1499` site; cache refusal probes also exit
  134 after printing expected output.
- Candidate owner CI `luanc` run `51641267746`, job `ASan + UBSan
  differential` (`159624278643`), failed on `run_dynamic_tests.lua`
  (`dynamic output` timeout, cold/warm timeout, corrupt cache no cached
  module) under GCC ASan/UBSan; the candidate is not green.

This is recorded as **`SEC-007` (High, CONFIRMED defensive reproduction;
Native Dynamic blocking)** in `SECURITY_FINDINGS.md`. It is reproduced only
under sanitizers so far; no exploit is claimed and no root cause is invented.
Independent triage probe `quality/security/sanitizer_triage.lua` separates
the direct JIT path, the external C fallback (`LUANC_JIT=0`) and an
unsanitized control on the same runner. Raw stdout/stderr are preserved as
`*-jit-raw.txt`, `*-fallback-raw.txt`, `*-control-raw.txt` in the artifact.

Final Security Lab run `51651530036` (`security-sanitizers` job
`159658514326`, artifact `security-sanitizers-51651530036`, lab `71bae5e`)
executed the fixed `quality/security/sanitizer_triage.lua`:

| Triage condition | Result | Evidence |
| --- | --- | --- |
| sanitized direct JIT (`LUANC_JIT` default) | **FAIL**: prints `step1 1 1`, then SEGV | ASan `SEGV on unknown address ... READ`; `#0 lnc_call luanc_rt.c:1499:11`; `#1 lnc_fn0 unit0.c:119`; raw `...-triage-jit-raw.txt` |
| sanitized external C fallback (`LUANC_JIT=0`) | **FAIL only at close**: stdout exact `step1..step4` | ASan `heap-use-after-free` at `lnc_jit_closestate:3738:21`, freed at `:3732:7`; raw `...-fallback-raw.txt` |
| sanitized cache-refusal host (never enters JIT) | **FAIL at close** after exact `load true true` output | same `lnc_jit_closestate` UAF; raw `...-perm-raw.txt` |
| unsanitized control (same host, `CC=cc`, sanitizer flags unset) | **PASS** rc 0, exact `step1..step4` output | raw `...-control-raw.txt` |

Interpretation (defensive, not an exploit claim): **SEC-007 is specific to
the direct x86-64 JIT path** (control and C-fallback execute the same
semantic workload correctly; fallback still hits the independent
`SEC-008` close UAF). `SEC-008` is the separate state-close
use-after-free at `lnc_jit_closestate` (saved `head` freed in the loop,
then `head->kind` read at line 3738); it affects any dynamic host that
closes with kind-5 dump modules and no kind-6 JIT-index sentinel, including
cache-refusal/no-JIT paths. Strict artifacts do not compile this dynamic
close path and pass the sanitized strict checks/candidate ASan differential.

Note: the earlier sanitized `jit_audit` probes also print
`heap-use-after-free` for the cache-refusal checks (`cache.world-writable-refused`,
`cache.symlink-not-laundered`, `fastlib.insecure-dir-not-used`) and SEGV in
the maps probe; these are the same SEC-008 (close path) and SEC-007 (JIT call)
defects respectively.

## Findings register status

| ID | Severity | Summary | Status at `007d5f4` |
| --- | --- | --- | --- |
| SEC-001 | Medium (High if untrusted scripts are accepted) | No built-in Native Dynamic cache budget/eviction or per-chunk quota; measured 205,198 LNCJIT1 blobs/602,958,481 bytes/410,396 files on official `constructs.lua`; retained closures keep RX mappings | **CONFIRMED open** — hardening/resource limitation |
| SEC-002 | Low (hardening) | Fastlib executable cache has no full-content hash verification before `dlopen` | **CONFIRMED open** — hardening |
| SEC-003 | Low (hardening) | LNCJIT1 parser uses 32-bit offset arithmetic and lacks full alignment/overlap validation | **CONFIRMED open** — hardening; no exploit demonstrated |
| SEC-004 | Informational | No sandbox/execution isolation; valid Lua/native code has process/user capabilities | **DOCUMENTED** architectural limitation |
| SEC-005 | Low (hardening) | CI workflows lack top-level `permissions:` in 4 files and actions use tag refs | **CONFIRMED open** — static review |
| SEC-006 | Informational | Native modules/cache/ABI signatures are compatibility/integrity checks, not authenticity; trusted code executes with user privileges | **DOCUMENTED** trust assumption |
| SEC-007 | **High** (Native Dynamic security acceptance blocker) | Sanitized direct JIT crashes under ASan/UBSan at `lnc_call` (`luanc_rt.c:1499`); C fallback/control do not hit this crash; dynamic/cache/fuzz/JIT probes and candidate owner ASan job fail | **CONFIRMED open** — blocking Native Dynamic; remediation requested |
| SEC-008 | **Medium** (close-path UAF) | `lnc_jit_closestate` frees `head` then reads `head->kind` at `luanc_rt.c:3738`; sanitized fallback and cache-refusal hosts exit 134 with ASan heap-use-after-free after correct output | **CONFIRMED open** — remediation requested |
| QA-003/035/036 | inherited semantic findings | Still separate from SEC; see `FINDINGS.md` and Q12 report | not closed by security lab; Q12 findings stress results recorded separately |

## Revision-specific recommendation

- **Strict AOT (`007d5f4`):** no JIT/direct-executable mapping is compiled or
  loaded in strict artifacts; the static/ABI/artifact audit and focused
  strict boundary checks pass, and the executed sanitized strict differential
  in candidate owner CI did not show the `SEC-007` failure. **However**, the
  historical Strict AOT rejection is not overturned by this focused Q12
  security round; full acceptance still needs the previously tracked
  conformance/CI gates and green owner checkpoint. No sandbox claim.
- **Native Dynamic (`007d5f4`):** **NOT SECURITY-ACCEPTED / BLOCKED** by
  `SEC-007` (High, confirmed sanitizer crash in the direct JIT path) and
  `SEC-008` (Medium, confirmed close-path UAF), plus open hardening items
  `SEC-001`–`SEC-003` and same-user-executable-cache trust (`SEC-002`,
  `SEC-006`) and non-sandbox architecture (`SEC-004`). Owner CI is red at
  this commit. Re-assessment requires a new pinned revision with:
  1. `SEC-007` and `SEC-008` fixed and independently re-tested under gcc
     and clang ASan+UBSan `-O0` (dynamic, cache, fuzz, JIT audit,
     direct-vs-fallback-vs-control triage) with no sanitizer diagnostic;
  2. cache/resource bounds verified (`SEC-001`), fastlib
     verification/remediation (`SEC-002`), parser hardening (`SEC-003`);
  3. green owner CI checkpoint and documented trusted-code scope;
  4. no claim of execution isolation (external isolation required for
     untrusted code).
- **Ecosystem / Interop:** Q11 historical focus remains unchanged; static
  audit confirms trust-boundary documentation and flags CI hardening
  (`SEC-005`), but this Q12 round does not re-evaluate Interop runtime
  behavior or grant ecosystem acceptance.

## Scope limits

- Linux x86-64 CI only; no independent macOS/Windows/ARM64 execution. No
  AArch64 direct JIT exists at `007d5f4`.
- No sandbox, authenticity, or same-user attack prevention is claimed.
- Results are revision- and run-specific; branch heads are not proof, and
  no exploit payload was produced.
