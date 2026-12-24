# TermLib quality lab

Independent verification of TermLib, LuaMake and LuaNC: differential testing
against PUC Lua 5.4, minimal reproductions, native-artifact and security
audits, LuaMake checks, seeded fuzzing and performance measurement.

The lab is deliberately separate from the product tests: it drives the public
CLI and the documented library API as black boxes, so a bug in the product's
own harness cannot hide a bug.

## Running (CI only)

Every compile and campaign runs in GitHub Actions, never on the developer
host (see `AGENTS.md`).

`.github/workflows/quality.yml` has three profiles:

| Profile | Trigger | Contents |
| --- | --- | --- |
| `quick` | pull request | TermLib suite, corpus at `-O1` + GC stress, inherited findings at `-O1` |
| `standard` | push to `feat/quality-lab` | quick + corpus at `-O0/-O1/-O2`, findings at every level, native/security/LuaMake audits, adapted official suite, PTY audit |
| `deep` | tag `quality-deep-*` | standard + Native Dynamic corpus, seeded fuzzing with reduction, Xmake differential, benchmarks; also LuaNC's PTY regression suites |
| `all` | tag `quality-all-*` | deep + every file of the official suite |
| `g11` | tag `quality-g11-*` | integrated product campaign: four LuaMake contract modalities, native distribution, Studio E2E, real terminals, soaks |
| `q11` | dispatch `profile=q11` | focused integrated DYNABI 6 + Interop validation: ABI/identity, compiler/corpus/official subset, QA-020 launcher, sanitizers, Studio QA-021, distribution reproducibility |
| `love` | dispatch `profile=love` + `interop_ref` | authentic LÖVE engine build, L1 + L2 + L3 + video + joystick + native audits + portable package run |
| `interop` | tag `quality-interop-*` | Interop SDK suite, artifact audit and no-regression suite from the published interop tree |

Every campaign step records a report and the **acceptance gate**
(`quality/scripts/gate.lua`) decides from this run's reports only: a missing
report fails, NEW corpus/repro/official results fail, audit or PTY FAILs
fail, fuzz crashes and sanitizers fail. XPASS entries and exploratory fuzz
diffs are listed for triage. `quality/scripts/provenance.lua` records the lab,
TermLib, LuaNC and Interop commits, the platform and the tool versions before
anything runs.

Manual dispatch accepts `luanc_ref`, `product_ref`, `interop_ref`,
`fuzz_count`, `fuzz_seed` and `official_all`, so any revision in the
repository can be audited without touching another agent's worktree.

## Layout

| Path | Purpose |
| --- | --- |
| `harness/lab.lua` | paths, pins, process execution, classification (`OK`, `STDOUT_DIFF`, `CRASH`, `TIMEOUT`, `SANITIZER`, `COMPILE_ERROR`) |
| `harness/run_corpus.lua` | differential corpus runner + baseline |
| `corpus/valid/` | tagged, deterministic differential programs |
| `corpus/fuzz-regressions/` | reduced reproductions saved by the fuzzer (deep run) |
| `repro/cases/`, `repro/run.lua`, `repro/baseline.txt` | one minimal case per inherited finding, repeated runs, FLAKY/UNSTABLE classification |
| `oracle/` | hash-pinned official Lua 5.4.9 suite fetch + adapter (never edited) |
| `fuzz/` | seeded valid-program generator, invalid-input mutator, reducer |
| `native/audit.lua` | is strict mode real AOT? (ELF, symbols, embedded source, execve trace, gcc/clang, Native Dynamic) |
| `security/audit.lua` | data-vs-code, restricted environments, dynamic cache, secrets |
| `luamake/audit.lua` | LuaMake behaviour, incrementality by compiler invocations, Xmake differential |
| `perf/bench.lua` | PUC vs LuaNC `-O0/-O1/-O2` vs LuaJIT, checksum-validated |
| `scripts/setup.sh` | materialize a revision read-only from the object database |
| `reports/` | committed evidence; `FINDINGS.md` is the registry |
| `PINS`, `REVISIONS.md` | exact commits and the revision/config matrix |

## Materializing a revision

```sh
quality/scripts/setup.sh 82073ee quality/.work/luanc      # LuaNC snapshot
LUANC_ROOT=$PWD/quality/.work/luanc lua5.4 quality/repro/run.lua --levels=1
quality/scripts/setup.sh e56c1ec quality/.work/product    # product snapshot
PRODUCT_ROOT=$PWD/quality/.work/product lua5.4 quality/luamake/audit.lua
```

Uncommitted edits of other agents are never used: only commits are archived.

## Status vocabulary

- `OK` / `PASS`: native exit code and stdout equal the oracle's.
- `STDOUT_DIFF`, `EXIT_DIFF`: semantic difference.
- `COMPILE_ERROR`: the compiler rejected a program the oracle accepts.
- `CRASH`, `TIMEOUT`, `SANITIZER`: process-level failure, always a finding.
- `FLAKY`, `UNSTABLE`: repeated runs disagree; the counts are reported.
- `SKIP`: the oracle itself cannot run the case in this environment.
- `KNOWN`: matches a verified baseline entry; `NEW` is a regression.

Diagnostic wording in stderr is not a contract and is not compared textually;
a signal, sanitizer report or timeout is always a failure.

## Current state

See `reports/FINDINGS.md` for the registry (17 findings, all in LuaNC,
reproduced across G5..G7), `REVISIONS.md` for the matrix and `HANDOFF.md` for
what is and is not verified.
