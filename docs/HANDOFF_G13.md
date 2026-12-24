# HANDOFF G13 - the consolidated integration, final phase

> **G14 continuation**: see `G14_STATE.md` for the four-front reconciliation
> (Quality Lab Q9 `2b18ee9` at product `2c4f2f8` with integrated LuaNC
> `ab920b2`/subtree `d560842`, DYNABI 4; later `978df44`/DYNABI 5 and
> `9ba5959`/DYNABI 6 at product `5dfe2e7` are distinct; Interop red), the
> G14.1-G14.5 work and the current candidate head. This file records the
> G13-Final state.

Branch `integration/g10-luanc`, pull request #1. Nothing is merged into
`main` and no release is published. This is the state after the G13-Final
round; the detailed record is `G13_STATE.md` and the acceptance report is its
G13.8 section.

## Where the integration stands

- **Conventional alpha (TermLib + LuaMake + Studio): approved.** Quality Lab
  Q5 (`ba5151c`) says APROBAR at the product `53d9671`, with QA-021 as a
  documented limitation: the Studio completion-popup assertion fails only in
  the long g11 job (3/3) and passes in a minimal job (3/3) at the same commit;
  reception and insertion work. The regression test is kept.
- **Candidate head**: `c0d83a9`, the merge of the LuaNC G8 checkpoint. The
  conventional product code is the approved `53d9671`; the later commits are
  a PTY test fix, CI workflows, docs and the experimental compiler merge. Its
  CI is the remaining gate before calling it validated.
- **LuaNC**: G8 `ff212b4` (DYNABI 4) is the consolidated revision, green in
  `luanc` 50953759610 and matrix 50953759651, merged in `c0d83a9`. Later G9
  tips are not chased. Experimental: Q5 does not approve it (QA-029, QA-031,
  QA-032, QA-033, QA-003, QA-023, QA-025, QA-026).
- **Native launcher**: QA-020 stays open in the lab's probe; this branch's
  masked probe passes. Experimental, outside the alpha claim.
- **Native distribution**: Q4 APROBAR; QA-030's root cause was the test
  deleting a live runtime file, and the identity check was right. The test now
  removes a harmless orphan.
- **LÖVE Native**: the LuaMake front-end (`love check`) is implemented and
  accepts the Interop examples; the runtime is not imported. Not executable in
  the lab yet. Interop SDK approved in its own scope at `9e300d8`.
- **Interop coordination**: `docs/love-native.md` names the owners and the
  integration point (`<sdk>/tools/love_aot.lua`). No worktree of another front
  is touched.

## Verified evidence

| Item | Evidence |
| --- | --- |
| Conventional alpha | Q5 at `ba5151c`: APROBAR (`53d9671`) |
| LuaNC G8 checkpoint | `ff212b4`, runs 50953759610 + 50953759651 green |
| TermLib suite after the merge | 726 passed, 0 failed (local, `c0d83a9`) |
| Four contract modalities + launcher probe | 22/22 each, local at `c0d83a9` |
| Studio E2E after the merge | 18/18, exit 0, local |
| Six native apps PTY | five visual equivalences match, no FAIL (local, after the torn-path normalization) |
| Native prefix use | C project compiles and runs with every interpreter masked (local) |
| Conventional distribution | `termlib-0.5.0-dev.tar.gz` 381 files `aef424bd…`, `luamake-0.5.0-dev.tar.gz` 76 files `4510be64…`; install 33 files, `--version`, uninstall to empty |

## Open

- CI of the candidate head (matrix, G10 integration, luanc).
- Quality Lab focused revalidation of the candidate: QA-021 in both jobs,
  QA-020 with the probe conditions stated, native distribution (QA-030
  mandatory). Pin LuaNC at `ff212b4`, Interop at `9e300d8` or its next green
  checkpoint. The pins live on the lab's branch (`quality/pins/*.pin`).
- Experimental components: LuaNC, native launcher, LÖVE Native. None is in
  the alpha claim.
- No merge into `main` and no release without the owner's authorization.

## How to resume

```sh
git -C <this worktree> status --short --branch
gh run list --branch integration/g10-luanc --limit 8
lua5.4 tests/run.lua
tcr -c 3 -m 2G lua5.4 tools/g10_native_contract.lua
LUA=lua5.4 python3 tests/studio_e2e.py
lua5.4 tools/dist.lua package
```
