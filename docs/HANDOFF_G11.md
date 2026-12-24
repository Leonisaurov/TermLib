# HANDOFF G11 - the consolidated integration

Branch `integration/g10-luanc`, PR #1. Nothing is merged to `main` and no
release is published. This is the state after G11.

## What is in the branch

- LuaNC G6 `82073ee` (merged `9e591d1`) and G7 `f449d3c` (verified by luanc run
  50766377074, merged `1924881`). G7's earlier candidates failed their CI and
  were not merged.
- The G11 general LuaMake fixes (see `CHANGELOG.md`, Generation 11) and the
  QA-001 `pairs` fix (`05ee4eb`) with its differential case.
- The Studio E2E race fix, the native distribution (apps, `luanc-run`, its own
  installer), `tools/dist_native_check.sh` and the G11 matrix/state docs.

## Verified (run IDs)

| Item | Evidence |
| --- | --- |
| Contract, four modalities, 22/22 each, no tolerated failure | g10 run 50773221605 |
| Native distribution: restore, relocate, C/Lua, package, `luanc-run`, strict AOT, six apps (interaction, exit 0, termios, idle CPU), uninstall | g10 run 50773221605 |
| Studio repeated E2E: 19 green ten-run sets (190 runs) since the fix | g10 workflow history |
| TermLib matrix (six Lua families, real terminals, ARM64 glibc/Bionic, Studio E2E) | matrix run 50773229507 |
| Corpus, 30 pinned repositories, final campaign | run 50790488715: 27 Xmake-buildable, 24 LuaMake-built, **23 equivalent** |

The final campaign ran on `5c6d516`, the last commit with code changes; later
commits are documentation. Full details in `G11_STATE.md`,
`external-projects.md` and `matrix.md`.

## Open blocks (real, reproduced)

- **benchbox**: Boost's cmake path needs xmake-repo's own `cmake.install`
  helper (Xmake internals).
- **yig_GMU-CS425**: sol2 3.5.0 requires Lua 5.4 through CMake; the resolver
  settles on Lua 5.5.1 + sol2 3.2.3 (it does not re-select an already
  resolved package on a later constraint).
- **raylib-xmake-starter**: the libxcb source chain (xcbproto); equivalent in
  two earlier rounds.
- **xmake-template**: the project imports Xmake's internal modules.
- **AmelieHeinrich_Termina** and **ttp**: both sides fail (GLFW in the
  runner; `tbox dev`).
- **pybind11_xmake**: divergent in the final run (LuaMake built it, Xmake
  failed).
- **QA-001 in the LuaNC branch**: it still has the 2-slot `__pairs` buffer;
  `git cherry-pick 05ee4eb` (the integration branch's file also carries G7's
  `clearerr`, so resolve by keeping both).
- G11.3 gaps: persistence and native-vs-interpreted screens for the five
  non-Studio apps (Studio's E2E covers both for Studio).

## Worktrees (isolated, untouched by G11)

- `../TermLib-luanc` - the LuaNC agent's.
- `../TermLib-quality` - Quality Lab's, with its own uncommitted work.
- No Interop worktree exists in this session.
