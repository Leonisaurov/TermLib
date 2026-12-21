# Methodology

## Principles

1. **Independent oracle.** PUC Lua 5.4.9 is the reference for semantics. The
   product's own harness and tests are reused only as black boxes.
2. **Published commits only.** Trees are materialized with
   `git archive` from the object database (`scripts/setup.sh`). An agent's
   uncommitted work is never evidence.
3. **Every finding has a minimal reproduction and a revision.** No claim
   without `file:line` or a runnable case plus its command.
4. **No result is inferred from a proxy.** Equal hashes do not prove an
   incremental rebuild was skipped; a binary without a `lua` symbol does not
   prove AOT; a sandbox without globals is not a security boundary.
5. **Unknown stays unknown.** `INCIERTO`/`SKIP` are reported, never promoted
   to PASS.

## Differential corpus

- Each program is deterministic (sorted output, no clock, no hash order) and
  prints tagged lines, so a mismatch names the exact case.
- For every program: run the oracle, then compile with the real LuaNC CLI at
  `-O0`, `-O1`, `-O2` and run the `-O1` executable with `LUANC_GCSTRESS=50`.
- Classification (`lab.classify`): sanitizer report -> `SANITIZER`; timeout ->
  `TIMEOUT`; signal -> `CRASH`; stdout diff -> `STDOUT_DIFF`; exit diff ->
  `EXIT_DIFF`; otherwise `OK`. stderr text is not compared (Lua never
  contracts diagnostic wording), but signals, sanitizers and timeouts always
  fail.
- `baseline.txt` lists verified known failures as `file<TAB>level<TAB>status`
  (level `*` = any level, used only for tracked nondeterminism). A failure not
  in the baseline is `NEW` and fails the run; a baseline entry that passes is
  reported `FIXED`. `--update-baseline` exists but is only used after
  re-verification.

Vocabulary mapping (as required by the mission): `OK` = PASS; an unlisted
failure = FAIL; a baseline failure = XFAIL (`KNOWN`); a baseline entry that
now passes = XPASS (`FIXED`); `SKIP` = the oracle cannot run the case here;
`ORACLE_ERROR` = environment failure; `TIMEOUT`, `CRASH`, `SANITIZER` are
reported separately and are never absorbed; behaviour the Lua manual does not
promise (e.g. evaluation order in `13_order.lua`) is recorded as
oracle-observed, not as a language guarantee.

## Nondeterminism

A finding is repeated a bounded number of times (5, 20 or 50). Outcomes are
aggregated: all equal -> that status; some OK and some not -> `FLAKY` with
`n/m runs OK`; several distinct failures -> `UNSTABLE` with the status list.
A wildcard baseline entry is only for such a tracked case, never to accept any
error. Example: QA-003 (`coroutine.wrap` error object) passed 20/20 as a
standalone snippet but failed 24/50 runs in the corpus executable - the
executable is the evidence, not the absence of a failure in the snippet.

## Official suite

- `lua-5.4.9-tests` from lua.org, SHA-256 pinned in `OFFICIAL.lock`, fetched
  (never vendored), MIT. The adapter never edits the suite.
- Each file first runs under PUC Lua 5.4 in the suite directory. A file the
  oracle cannot run here is `SKIP`, not a LuaNC result.
- Files the oracle passes are compiled and run natively. `PASS` requires exit
  0 and the oracle's stdout; `COMPILE_ERROR`, `FAIL`, `CRASH`, `TIMEOUT` and
  `PASS_STDOUT_DIFF` are all reported per file, with the exact diagnostic.
- Files needing the C API, the C debug library, `string.pack`, multi-GB
  memory or debug hooks are excluded from the default set and listed in
  `oracle/run_official.lua`; `--all` runs them anyway.

## Fuzzing

- Seeded generator of valid Lua programs (`generate.lua`) and a mutator for
  invalid inputs. Same seed -> same program.
- Every program is compared against the oracle at several levels; failures are
  delta-reduced (`reduce.lua`) while the exact failure class is preserved, then
  saved under `corpus/fuzz-regressions/` with seed, level and command.
- Invalid inputs are classified: `CLEAN_REJECT`, `ACCEPTED` (still valid Lua),
  `DIAG_FORMAT` (missing documented column, tracked as QA-010), `INTERNAL`,
  `BAD_DIAG`, `CRASH`, `TIMEOUT`, `UNEXPECTED_EXIT`.
- A crash or timeout is never absorbed by a wildcard.

## Native AOT audit

Distinguishes three things: strict AOT, Native Dynamic and future native
modules. Checks: real ELF output, no liblua dependency, no PUC VM symbols, no
`\27Lua` bytecode, no embedded source text, generated C is direct code
(`lnc_*`, no `luaV_execute`/`OP_*` dispatch), `strace` shows no child
interpreter, gcc and clang give equivalent programs, empty environment and
empty directory still work, Native Dynamic references `dlopen` while strict
does not, and strict `load` refuses runtime code while dynamic needs the
compiler at run time. Absence of a symbol named `lua` is never used as proof.

## Security

Black-box probes on documented interfaces: serialized data must stay data
(no execution, no library reach), a restricted script environment is
namespacing (not a full boundary) and is tested as such, dynamic-cache
permissions (0700 creation, world-writable and symlink laundering refused,
corruption rejected and rebuilt, weird paths, concurrent cold writers),
secrets never echoed by the CLI. Each finding carries severity, necessary
conditions, impact, reproduction and recommendation.

## LuaMake

Artifact behaviour (built binary runs), incrementality by **real compiler
invocations** through a logging `cc` shim on PATH (zero calls for a no-op,
one per changed translation unit), header dependency propagation, parallel
build equality, clean, install/uninstall, cancellation followed by a rebuild,
byte-identical reproducibility, and the Xmake differential on identical
sources when `xmake` is available (deep profile). LuaMake incompatibilities,
missing dependencies and runner problems are reported separately.

## Acceptance policy

- **Acceptance is decided on a pinned candidate.** Every report pins its
  commits; when the audited branch moves, the run reports changed statuses as
  NEW/XPASS and a triage updates the baselines or declares a regression.
  Tip-following runs are exploratory until their triage; a candidate is
  accepted only when its pinned run is green.
- **XFAIL** is a baseline entry verified at a named revision: it is reported
  as KNOWN and does not block.
- **XPASS** (a baseline entry that now passes) is reported and must be
  triaged: either the fix is real (remove the entry and make the case a
  mandatory test) or the case is nondeterministic (keep it explicit, never a
  wildcard).
- **NEW** (unlisted failure, or a listed one whose status changed) blocks
  acceptance.
- A baseline entry may carry a **signature** (for a crash, `signal 6`): a
  crash that changed signal is NEW, not KNOWN.
- **No wildcards**: levels are listed explicitly for every entry.
- **Memory errors and unexpected aborts** (CRASH, SANITIZER) always block,
  including in exploratory fuzz campaigns.
- **Unexecuted is never PASS**: a missing report or status file is a gate
  failure; SKIP means the oracle itself could not run the case and is never
  counted as a product result.
- Exploratory campaigns (fuzz diffs, dynamic corpus, benchmarks, full
  official suite) publish their reports and are triaged in `FINDINGS.md`;
  they do not silently turn green either.

## Performance

Same source for every engine; the printed checksum must equal the oracle's or
the timing is discarded as `MISMATCH`. Warm-ups are discarded, samples are
reported as median/min/max with the sample count, and the host (CPU, OS,
cores, compiler and interpreter versions) is recorded. Improvements are never
derived by comparing measurements taken on different hosts.
