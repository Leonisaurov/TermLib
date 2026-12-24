# Release-readiness checklist (G14)

Candidate: `integration/g10-luanc`, code head `eb797c0` (integrated DYNABI 6
compiler `9ba5959` merged as `21b013f`, plus the Interop I5 tree migrated
onto DYNABI 6 in `fd437e8`/`066cb34`, completed in `88741fa`, io.popen
fallback `b5d763c`, and Windows probes + Android prototype `d5debb0`, require-alias/platform fixes `78933ed`, concurrent CI fixes `82ce115`, stable window/macOS dylib/toolchain fixes and G14 docs `6aac559`, Termux stub executable fixes `8cf8ae4`, `3a282ac`, `ba21510`, reproducible tar modes/cache exclusion `db1cecd`, macOS ad-hoc codesign + `.luamake` asset exclusion `fcd15c3`, macOS package diagnostics `4e1d129` / `804efa6`, sdl2-compat libSDL3 bundling `a55476f`, -O0 sanitizer CI build `eb797c0`)
followed by docs commits. The last fully green conventional checkpoint before the
Interop integration is `465793b`; the `eb797c0` CI runs are recorded in
`G14_STATE.md`. Nothing is merged into `main`; no release or publication has
been performed. Q9 is closed and its verdicts/pins are unchanged; a focused
Q11 campaign for `eb797c0` is requested in `docs/Q11_INTEROP_REQUEST.md` and
has no verdict yet.

The checklist is a gate, not a plan: an item is ticked only with evidence at
the named commit.

## 1. Completed and independently validated

| Item | Evidence |
| --- | --- |
| TermLib conventional (library, six applications) | Quality Lab Q5 APROBAR (`53d9671`), Q9 APROBAR (`2c4f2f8`); TermLib suite 744/744 at the G14 head; suite job green at `465793b` |
| LuaMake conventional (resolver, packages, lockfiles) | Q5 (`53d9671`) / Q9 (`2c4f2f8`) APROBAR; LuaMake audit green in Q9 at `2c4f2f8` |
| Studio (conventional) | Q5 (`53d9671`) / Q9 (`2c4f2f8`) APROBAR CON CONDICIONES / CON UNA LIMITACIÓN DOCUMENTADA (QA-021, see limitations) |
| Native distribution: install, upgrade, rollback, relocate, use masked, uninstall | Q4/Q7/Q9 (`2c4f2f8`) APROBAR; G10 integration jobs at `d1a13e0` (51489335920) and `465793b` (51502163337) pass `tools/dist_native_check.sh` including the unchanged runtime file set across upgrade/rollback and the launcher with `LUA` unset and explicit override |
| Four LuaMake contract modalities (conventional, native, native+LuaNC backend, masked interpreters) | G10 integration 51489335920: 22/22 each |
| Interop SDK (its own declared scope) | Q4/Q6 APROBAR at `9e300d8`; Q9 **NO VERIFICADO** (Q9 candidate `610c40a` had red CI) |
| Conventional distribution candidate build | `lua tools/dist.lua package` reproducible (two consecutive builds byte-identical); install 33 files, `--version`, uninstall to empty |

Q9 independently evaluated product `2c4f2f8` with integrated compiler subtree
`d560842` (`ab920b2` + 3 integration patches), **DYNABI 4**. The later DYNABI
5 (`978df44` merged `4805c45`), DYNABI 6 (`9ba5959` merged `21b013f`, product
`5dfe2e7`) and the DYNABI 6 + Interop integrated candidate `eb797c0`
(runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c`) are
distinct and are **not** covered by Q9. The `eb797c0` verdict is requested
(Q11) and pending; passing CI (including the integration CI's Quality lab
workflow run) is not independent acceptance.

## 2. Completed, awaiting independent validation

| Item | What was verified locally / in the integration CI | Needed |
| --- | --- | --- |
| QA-020 probe fix (`env -u LUA` default, explicit override) | contract probe + override PASS in CI at `d1a13e0`, `465793b` and `5dfe2e7` | Independent Quality Lab re-execution in a triggered focused campaign (no active Q10) |
| QA-021 attribution and E2E precondition label | reproduction with the server hidden from PATH matches the g11 signature exactly; 19/19 with the server on PATH | Focused independent validation with the server exported on PATH (no active Q10) |
| Studio G14 round (`buildstate`, diagnostics navigation, search options, Alt-O outline in E2E, 5 s workspace persistence, full key list) plus LOVE create/configure/check/build/run/package actions and palette PTY E2E (`78933ed`/`eb797c0`) | `test_studio` and `test_love` green in suite 752/752; Studio E2E 19/19 (exit 0) at `465793b`; LOVE palette helpers unit-tested | Focused independent validation (Q11 requested for `eb797c0`) |
| LOVE Native lifecycle through LuaMake (`eb797c0`) | `init --template love-native` → `love check` (all-diagnostics validation, DYNABI/ABI identity) → `build` → `run` → `package` for starter and real L2 game; unit suite 752/752, compiler 100/100, multistate 2/2, Interop 25/25 locally; CI jobs `love-native-luamake`, Linux x86-64/ARM64 lifecycle, macOS/Windows portable lifecycle, 100 L3 stress runs under GC stress | Q11 independent validation; CI runs at `eb797c0` recorded in `G14_STATE.md`; Android NativeActivity prototype executed in a local Android 14 x86_64 emulator (`docs/ANDROID_PROTOTYPE.md`; physical devices not available) |
| Integrated compiler: DYNABI 6 (`9ba5959` merged as `21b013f`; historical integration product `5dfe2e7`) | compiler checkpoint green (own CI): `luanc` 51501693144 + `matrix` 51501693145 at `9ba5959`; merged cleanly (3 integration patches kept), suite 744/744, Studio E2E 19/19, runtime signature `b6fdf0f1a7763e4b` (historical `5dfe2e7`; current integrated candidate `eb797c0` uses `e15efcb726b4e995` / header `ce4f032c1d64eb6c`); integration CI at `5dfe2e7`: G10 integration 51510395940 success (22/22 ×4, probe + override, distribution), matrix 51510400289 + 51510395853 success, Quality lab 51510400321 success (CI workflow), luanc 51510400279 all success including six native apps PTY except a runner-cancelled macOS (re-run requested). Q9 evaluated the earlier **DYNABI 4** product `2c4f2f8` (subtree `d560842` based on `ab920b2`), not `978df44`/DYNABI 5 or DYNABI 6 | Independent Quality Lab verdict pending/unavailable; `5dfe2e7` incorporates validated compiler checkpoint `9ba5959`, so a focused-validation trigger exists at that exact product commit (no active Q10 campaign; Q11 requested on `eb797c0`) |
| Corpus union 25/30 (`raylib-xmake-starter` equivalent after the xcbgen image fix) | selective run 51473377279 at `397bd48` | next full campaign when convenient (not a release gate) |

## 3. Experimental (not approved; outside any alpha claim)

| Track | State |
| --- | --- |
| LuaNC compiler | Q9 at product `2c4f2f8` (compiler subtree `d560842` = `ab920b2` + 3 patches, **DYNABI 4**): AOT strict **RECHAZAR** (official suite 9/32 PASS, 5 NEW) and Native Dynamic **RECHAZAR** (15/32 PASS, 7 NEW); QA-003/023/025/026/031/032/033/035/036. Independent LuaNC `b29a86f`/`8c9ed1e` used **DYNABI 5** and was not accepted. The G12 checkpoint `978df44` (DYNABI 5, merged `4805c45`, own CI green) and the G12.6/DYNABI 6 checkpoint `9ba5959` (merged `21b013f`, product `5dfe2e7`, own CI green) are distinct integration candidates, not accepted compilers; independent verdict for `5dfe2e7` is pending/unavailable. |
| Native launcher (`luamake`-generated target launcher) | QA-020 **RECHAZAR** at Q9 product `2c4f2f8`; open at the lab until independent re-execution of the fixed probe in a triggered focused campaign (no active Q10); `$LUA` precedence documented |
| LÖVE Native | experimental and opt-in; Q9 **RECHAZAR como experimental** (Q9 evaluated the earlier state at `2c4f2f8`); I5 `9c682b9`/`aa0bc24` owner CI 51515845512 green (11/11) and integrated onto DYNABI 6 in `eb797c0` with LuaMake lifecycle, platform packages (Linux portable, Windows PE, macOS dylib bundle), Studio actions and `love-native.json` manifests. Q11 independent validation requested and pending; Android NativeActivity AOT prototype executed only in a local Android 14 x86_64 emulator (`docs/ANDROID_PROTOTYPE.md`), not physical devices or LÖVE Android |
| Interop SDK | approved only in its own scope at `9e300d8` (Q4/Q6); Q9 at `2c4f2f8` **NO VERIFICADO**. I5 `9c682b9` is owner-CI green and integrated into `eb797c0` on DYNABI 6 (runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c`); Q11 focused validation requested, not independently verified yet |

## 4. Blocked component integrations

| Component | Blocked on |
| --- | --- |
| LuaNC G12.6 / DYNABI 6 (`9ba5959`, integrated `eb797c0`) | merged as `21b013f`, interop hooks integrated in `eb797c0`; Q11 independent Quality Lab verdict pending (not inherited from Q9 at `2c4f2f8`); CI runs at `eb797c0` recorded in `G14_STATE.md` |
| Interop / LÖVE Native (`9c682b9`, integrated `eb797c0`) | integrated onto DYNABI 6 with LuaMake lifecycle, platform packages and Studio actions; owner CI green; Q11 independent validation pending; Android NativeActivity AOT prototype executed in a local Android 14 emulator (`docs/ANDROID_PROTOTYPE.md`), while LÖVE Android and physical-device validation remain the next portability front |

## 5. Known limitations

- **QA-021**: documented limitation of the alpha; context-dependent lab
  assertion caused by `lua-language-server` missing from PATH in the lab's
  g11 step (`GITHUB_PATH` is not applied inside the running step). The
  regression test is kept; the E2E now names the condition.
- **Native launcher / LuaNC / LÖVE Native**: see experimental table.
- **LuaNC documented limitations** (`compiler/docs/limitations.md`):
  L-026 (strict AOT has no bytecode loader for `load(string.dump(f))`),
  L-038 (the high-volume `constructs` workload still exceeds the 900 s
  official timeout because every distinct `load()` chunk requires external
  native C compilation; no interpreter or bytecode VM is introduced to
  evade this), L-011 (debug locals/C-stack temporary differences) and
  L-023 (GC semantic differences) remain documented.
  QA-003, QA-023, QA-026, QA-035 and QA-036 are **not independently
  closed**; Quality Lab Q9 remains closed and no Q10 campaign is active.
- A lone ESC in Studio is resolved after the terminal read timeout; key
  sequences closer than that can merge (documented in `pending.md`; tested
  interval in the E2E).
- Corpus: 5 of 30 not equivalent, classified as Xmake internals (benchbox,
  xmake-template), upstream both-fail (Termina, ttp) and environment
  divergent (pybind11_xmake); no project-specific exception.
- Studio: no integrated terminal, no clipboard; definition/hover/palette are
  not driven by the E2E.

## 6. Distribution tracks and their guarantees

Six tracks, never collapsed into one verdict:

1. **TermLib conventional** - pure Lua library and apps on a Lua interpreter.
2. **LuaMake conventional** - `bin/luamake` + `luamake/` on a Lua interpreter.
3. **TermLib Native** - native distribution (LuaNC-compiled apps and
   LuaMake), installable/relocatable/upgradeable, no interpreter needed to
   run; launcher override `$LUA` documented.
4. **LuaNC** - experimental compiler/runtime; not accepted.
5. **Interop SDK** - separate front, accepted in its own scope only.
6. **LÖVE Native** - experimental, opt-in; Interop-owned implementation.

**Distribution hashes**: the archive includes `docs/`, so any documentation
commit changes the `.tar.gz` bytes. The hashes recorded in `G14_STATE.md`
were regenerated from a clean `git archive` of the final code commit
`eb797c0` (two runs byte-identical: TermLib 395 files `41fa3118...`,
LuaMake 76 files `9c573300...`; install/uninstall left 0 entries) and
belong to that exact tree, not to any later docs commit; at a release tag
they must be regenerated with `lua tools/dist.lua package` and published
from that build. No stale hash is reused (earlier `88741fa` hashes were 393
files `a7d566de...` / 76 files `a19bf48a...`; intermediate `6aac559` 395
files `df844f26...` / 76 files `dc95692e...`; `8cf8ae4` `93ab08af...` / `163d2e51...`; `ba21510` `9f8b04fe...` /
`cf1903ba...`; `fcd15c3` `5bdfad94...` / `6486bcc7...`; `a55476f` `d788ea0b...` / `8b66e186...`).

## 7. Infrastructure failures (not product failures)

- GitHub Actions runner shortages: a `macOS (clang)` job was cancelled on a
  superseded head (`397bd48`, 51473376993); the rerun/next head completed it
  green (`ab7bb60` 51478943475, `d1a13e0` 51489342074).
- Pushes cancel the previous workflow run in the same concurrency group;
  `cancelled` on a superseded head is not a product failure (e.g. `luanc`
  51488224034 on `51bf851`).
- The external corpus mirror needed pinning; the Bionic job's Termux mirror
  is pinned with `TERMUX_PKG_NO_MIRROR_SELECT=1` and `openssl` installed.

## 8. Gates before publication (owner authorization still required)

1. Independent Quality Lab validation concludes for the exact candidate commit
   `eb797c0` (Q11 request in `docs/Q11_INTEROP_REQUEST.md`; Q9 is closed and
   its verdicts are unchanged). QA-020 and QA-021 conditions must be
   addressed; unresolved findings are recorded, not hidden.
2. The candidate head's own CI is green at that exact commit (complete the
   `eb797c0` luanc-interop, matrix, G10 integration, luanc and quality
   workflow runs; record actual IDs/results in `G14_STATE.md`).
3. Distribution candidates rebuilt at the release tag with fresh hashes;
   install/upgrade/rollback/relocate/uninstall re-verified (`dist_native_check.sh`
   and the conventional install check).
4. Release notes carry QA-021 with its regression test and the six-track
   separation; experimental components are not advertised as supported.
5. Explicit owner authorization for a version tag, `main` merge or any
   publication. None of these has been done.
