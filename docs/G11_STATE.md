# G11: consolidating the TermLib + LuaNC integration

Branch `integration/g10-luanc`, PR #1 (never merged by the agents). Every
number below is a run, not an expectation. Heavy work runs in GitHub Actions
only.

## Rules of the generation

- Preserve the LuaNC, Quality Lab and Interop worktrees (no Interop worktree
  exists in this session; nothing of theirs was touched).
- Merge only checkpoints whose own CI is green, with reviewable merges and no
  force-push.
- Never declare as executed what only compiled, and never as compatible what
  was not compared with the reference.

## Checkpoints

| What | Ref | State |
| --- | --- | --- |
| LuaNC G6 | `82073ee` | merged at `9e591d1` (dynamic `package.path`, PTY harness, `luanc-run`) |
| LuaNC G7 | `f449d3c` | CI green (luanc run 50766377074), merged at `1924881` (io.read semantics, PTY suite, extended contract) |
| Final code commit | `5c6d516` | the last commit with code changes; later commits are documentation only |

G7's first two published candidates failed their CI (Lua 5.5.1 unit job, then
macOS and PTY/differential jobs) and were not merged; only `f449d3c` was.

## G11.2 - native contract without exceptions

`tools/g10_native_contract.lua` no longer tolerates a failure
(`KNOWN_NATIVE_LIMIT` removed): every modality must run exactly 22 checks,
exit 0 and print no `FAIL`.

| Modality | Result |
| --- | --- |
| Conventional LuaMake | 22/22 |
| Native LuaMake | 22/22 |
| Native LuaMake + LuaNC backend | 22/22 |
| Native LuaMake, every interpreter masked | 22/22 |

Evidence: g10 workflow run 50773221605, job "Native LuaMake contract".

## G11.3 - native applications

G7 fixed the terminal read semantics (`clearerr` before each read, the
reference behaviour: a timed-out read no longer poisons the stream). Measured
in CI on the native distribution (g10 run 50773221605):

- Six applications render their expected screen marker, react to a key (or
  a terminal resize), exit 0 on the quit key, restore canonical/echo termios
  and stay at 0-7% of one core while idle.
- The earlier measurement (before G7) was exit -15 for all six, termios not
  restored and 86-88% CPU: the same check, failing honestly.
- `monitor` quits on Ctrl-C (the default App key); its footer claimed Ctrl-Q
  and said so nowhere in the code, so the footer was corrected.
- Studio's full interaction remains covered by `tests/studio_e2e.py`, a
  mandatory matrix job.

Not covered yet, and not claimed: persistence for the five non-Studio apps
and a native-vs-interpreted screen comparison for them. Studio's E2E covers
both for Studio.

## G11.4 - the native distribution

`tools/dist.lua native` builds `termlib-native-<version>.tar.gz` with:

- `bin/luanc`, `bin/luamake` (native) and `bin/luanc-run` (G6.1);
- the six applications compiled natively under `apps/`;
- the LuaMake sources the package driver needs, the LuaNC C runtime under
  `share/luanc/runtime`, and its own installer/uninstaller at
  `share/luamake-native/dist.lua`;
- docs and a per-file `MANIFEST.sha256`.

`tools/dist_native_check.sh` is the acceptance check, run as its own CI job:
build, manifest verification, install with the artifact's own installer,
delete of the unpacked tree, prefix relocation, then with every Lua
interpreter masked: a C project, a Lua project through `luanc-run`, a
package installed from a local repository (and listed), explicit strict AOT
compilation, the six applications on a PTY (the G11.3 contract), and a
complete uninstall to an empty prefix. A host Lua is needed only to run the
installer/uninstaller; the installed stack never invokes one.

## G11.5 - Studio

The intermittent failure at the final Ctrl-Q left the process alive
(`code None`). Measured cause: the PTY reaches EOF when the application
closes its terminal in `cleanup`, which happens *before* the LSP shutdown and
the session save; the test polled immediately and raced the exit. The test now
waits for the process with the remaining stage budget, and prints the final
screen, stage times and `/proc` state plus children when it fails.

After the fix: nineteen consecutive ten-run CI sets green (190 runs) and no
recurrence of the Ctrl-Q exit failure, against one failure in ten before it.
The only failed set in that window was an unrelated test bug (the E2E wrote
its log before `build/` existed), fixed in `bc6a7b2`. The mandatory single
Studio E2E runs in the matrix job.

## G11.6 - Quality Lab findings

`docs/G11_QA_TRIAGE.md` records the triage: QA-001 (a 3-result `__pairs`
call into a 2-slot buffer, stack smashing) was reproduced and fixed here with
a differential case; the other findings still reproduce in the runtime and
belong to LuaNC's own work. The Quality Lab security and native audits pass
at the newer pins.

## G11.1 - the corpus of 30

Full campaigns (4 shards, the 30 pinned repositories, reference Xmake vs
luamake):

| Run | Commit | Equivalent | LuaMake-built | Not equivalent |
| --- | --- | ---: | ---: | --- |
| 50774821869 | `bc32dcc` | 22 | 23 | 5 incompatible, 2 both-fail, 1 divergent |
| 50781260174 | `0194cde` | 22 | 23 | same |
| **50790488715** | **`5c6d516`** | **23** | **24** | 4 incompatible, 2 both-fail, 1 divergent |

The last campaign is the definitive one: it runs on the last commit with code
changes (`5c6d516`); everything after it is documentation. `frpc` became
equivalent in it (the structured `add_deps` configs), `pybind11_xmake` is
divergent (LuaMake builds it; the Xmake side failed in that run), and
`raylib-xmake-starter` was equivalent in two earlier rounds (the X11 package
chain is environment-dependent). Per the union rule used since G9, 24 of the
30 distinct repositories have been equivalent at least once with evidence,
and 23 are equivalent in the final single comparable campaign.

The rounds of fixes and the per-project causes are in
`docs/external-projects.md` (G11 section). After round 12 (`frpc` became
equivalent) the remaining non-equivalent projects are:

| Project | Cause |
| --- | --- |
| benchbox | Boost's cmake path needs xmake-repo's own `cmake.install` helper |
| yig_GMU-CS425 | sol2 3.5.0 needs Lua 5.4 through CMake; the resolver settles on Lua 5.5.1 + sol2 3.2.3 |
| raylib-xmake-starter | libxcb source build (xcbproto) - equivalent in two earlier rounds |
| xmake-template | the project imports Xmake's internal modules |
| AmelieHeinrich_Termina | both fail: GLFW C sources in the runner |
| ttp | both fail: `tbox dev` branch; Xmake cannot build it either |
| pybind11_xmake | divergent: LuaMake builds it, Xmake failed in that run |

## Open blocks

- The LuaNC branch still has the QA-001 buffer overflow: take `05ee4eb`.
- Persistence and native-vs-interpreted screens for five apps (G11.3).
- The corpus workflow's xmake-repo is shared and not pinned; the project
  commits and versions are.
