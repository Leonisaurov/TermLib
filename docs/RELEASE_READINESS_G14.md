# Release-readiness checklist (G14)

Candidate: `integration/g10-luanc`, validated checkpoint `465793b` (every
workflow green; code identical to `d1a13e0` plus the `test_love` fixture),
followed by documentation commits. Nothing is merged into
`main`; no release or publication has been performed.

The checklist is a gate, not a plan: an item is ticked only with evidence at
the named commit.

## 1. Completed and independently validated

| Item | Evidence |
| --- | --- |
| TermLib conventional (library, six applications) | Quality Lab Q5 APROBAR (`53d9671`), Q9 APROBAR (`2c4f2f8`); TermLib suite 744/744 at the G14 head; suite job green at `465793b` |
| LuaMake conventional (resolver, packages, lockfiles) | Q5/Q9 APROBAR; LuaMake audit green in Q9 |
| Studio (conventional) | Q5/Q9 APROBAR CON CONDICIONES / CON UNA LIMITACIÓN DOCUMENTADA (QA-021, see limitations) |
| Native distribution: install, upgrade, rollback, relocate, use masked, uninstall | Q4/Q7 APROBAR; G10 integration jobs at `d1a13e0` (51489335920) and `465793b` (51502163337) pass `tools/dist_native_check.sh` including the unchanged runtime file set across upgrade/rollback and the launcher with `LUA` unset and explicit override |
| Four LuaMake contract modalities (conventional, native, native+LuaNC backend, masked interpreters) | G10 integration 51489335920: 22/22 each |
| Interop SDK (its own declared scope) | Q4/Q6 APROBAR at `9e300d8`; not re-verified in Q9 |
| Conventional distribution candidate build | `lua tools/dist.lua package` reproducible (two consecutive builds byte-identical); install 33 files, `--version`, uninstall to empty |

## 2. Completed, awaiting independent validation

| Item | What was verified locally / in the integration CI | Needed |
| --- | --- | --- |
| QA-020 probe fix (`env -u LUA` default, explicit override) | contract probe + override PASS in CI at `d1a13e0` and `465793b` | Quality Lab Q10 re-execution |
| QA-021 attribution and E2E precondition label | reproduction with the server hidden from PATH matches the g11 signature exactly; 19/19 with the server on PATH | Quality Lab Q10 with the server exported on PATH |
| Studio G14 round (`buildstate`, diagnostics navigation, search options, Alt-O outline in E2E, 5 s workspace persistence, full key list) | `test_studio` 37/37, `test_love` 11/11, E2E 19/19 (exit 0), suite 744/744, matrix job at `465793b` | Q10 "latest Studio changes" |
| Integrated compiler: DYNABI 6 (`9ba5959` merged as `21b013f`; previously validated DYNABI 5 `978df44` merge `4805c45`) | compiler checkpoint green: `luanc` 51501693144 + `matrix` 51501693145 at `9ba5959`; merged cleanly (3 integration patches kept), suite 744/744, Studio E2E 19/19, runtime signature `b6fdf0f1a7763e4b`; integration CI at `5dfe2e7`: G10 integration 51510395940 success (22/22 ×4, probe + override, distribution), matrix 51510400289 + 51510395853 success, Quality lab 51510400321 success, luanc 51510400279 all success including six native apps PTY except a runner-cancelled macOS (re-run requested) | Q10 at the exact product commit after its CI is green |
| Corpus union 25/30 (`raylib-xmake-starter` equivalent after the xcbgen image fix) | selective run 51473377279 at `397bd48` | next full campaign when convenient (not a release gate) |

## 3. Experimental (not approved; outside any alpha claim)

| Track | State |
| --- | --- |
| LuaNC compiler | Q9: AOT strict and Native Dynamic RECHAZAR; official suite 9/32 and 15/32; QA-003/023/025/026/031/032/033/035/036. The G12 checkpoint `978df44` is merged as an integration candidate, not an accepted compiler. |
| Native launcher (`luamake`-generated target launcher) | QA-020 open at the lab until Q10 re-executes the fixed probe; `$LUA` precedence documented |
| LÖVE Native | experimental and opt-in; runtime not imported; no independent lab execution |
| Interop SDK | approved only in its own scope at `9e300d8` |

## 4. Blocked component integrations

| Component | Blocked on |
| --- | --- |
| LuaNC G12.6 / DYNABI 6 (`9ba5959`) | validated and merged as `21b013f`; only its integration CI and Quality Lab validation remain. It is the single ABI migration target for Interop. |
| Interop / LÖVE Native (`abb7337`) | no green mandatory CI checkpoint (matrix 51502732151 fails; `luanc-interop` queued); still DYNABI 4 -> rebase directly onto the accepted DYNABI 6 runtime (`9ba5959`) and rebuild modules; then the 7 integration requirements in `INTEGRATION_LEDGER.md` |

## 5. Known limitations

- **QA-021**: documented limitation of the alpha; context-dependent lab
  assertion caused by `lua-language-server` missing from PATH in the lab's
  g11 step (`GITHUB_PATH` is not applied inside the running step). The
  regression test is kept; the E2E now names the condition.
- **Native launcher / LuaNC / LÖVE Native**: see experimental table.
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
commit changes the `.tar.gz` bytes. Hashes recorded in `G14_STATE.md` belong
to the commit named there and are **not** evidence for a later tree; at a
release tag they must be regenerated with `lua tools/dist.lua package` and
published from that build. No stale hash is reused.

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

1. Quality Lab Q10 concludes at the exact integration head with QA-020 and
   QA-021 conditions addressed; unresolved findings are recorded, not
   hidden.
2. The candidate head's own CI is green at that exact commit.
3. Distribution candidates rebuilt at the release tag with fresh hashes;
   install/upgrade/rollback/relocate/uninstall re-verified (`dist_native_check.sh`
   and the conventional install check).
4. Release notes carry QA-021 with its regression test and the six-track
   separation; experimental components are not advertised as supported.
5. Explicit owner authorization for a version tag, `main` merge or any
   publication. None of these has been done.
