# HANDOFF G11 - consolidating the TermLib + LuaNC integration

Branch: `integration/g10-luanc` (PR #1, never merged by the agents).
Worktrees preserved and untouched: `../TermLib-luanc` (LuaNC agent),
`../TermLib-quality` (Quality Lab). There is no Interop worktree in this
session; nothing of theirs was modified.

## Where things stand

- LuaNC G6 (`82073ee`) merged (`9e591d1`): dynamic `package.path`, PTY
  harness, `luanc-run`. G7 is published (`9015d7a`, G7.0-G7.6) but its CI
  failed on the Lua 5.5.1 unit job, so it is NOT merged yet: merge it only
  after its run is green. Expected conflicts: `.gitignore` and
  `tests/studio_e2e.py` (resolve keeping both sides); `luanc_lib.c`
  auto-merges.
- The G6 merge brought a stray 3.5 MB `notes` binary; it was removed on the
  integration branch (`7226f04`) without rewriting the LuaNC history.
- QA-001 (`pairs` wrote a 3rd result into a 2-slot array) is fixed here
  (`05ee4eb`, differential `pairs_metamethod.lua`). The LuaNC branch still
  has the bug: it can take the commit with `git cherry-pick 05ee4eb`.
  The Quality Lab report's claim that Lua 5.4 removed `__pairs` is wrong
  (only `__ipairs` was removed); the fix keeps the metamethod.

## Verified on this branch

- LuaMake contract, four modalities, no tolerated failure: conventional,
  native, native + LuaNC backend and native with masked interpreters all
  22/22 (`tools/g10_native_contract.lua`; G6 made the last two L-007 checks
  pass). CI: "Native LuaMake contract" job.
- Studio E2E: the intermittent final Ctrl-Q failure was a race (the PTY
  reaches EOF when the app closes the terminal in cleanup, before the LSP
  shutdown finishes; the test polled immediately). The test now waits for
  the process, bounded by the stage timeout, and dumps `/proc` state,
  children and stage times on failure. Five consecutive ten-run CI sets
  (50 runs) passed after the fix; before it, run 9 of 10 failed.

## Corpus (G11.1): targeted rounds

The 30 pinned repositories are in `corpus/g10_manifest.lua`. Campaigns run
only in CI (`.github/workflows/corpus.yml`, workflow_dispatch, `shards=1`,
`only=benchbox,frpc,GMU,xmake-template,Termina,ttp,raylib`).

General fixes driven by the rounds:

- version objects for package scripts (`version():ge`, string forwarding),
- versionless git packages resolve to their default branch,
- fallback to the next declared URL when a mirror is dead,
- `os.trycp` (and a non-erroring `os.tryrm`) in the package sandbox,
- `package:dep(name):fetch()` receives the dependency manifests,
- `b2.install` (Boost's own b2) and a loadable `b2.load`,
- alias-namespaced versions in URL substitution (`xorg:2023.2` -> `2023.2`)
  paired with each alias' own hash,
- `import("b2.install")` is the function itself, as Xmake returns it.

Environment causes, not LuaMake: Termina needs GL/X11 headers (installed in
the corpus workflow) and still fails on GLFW with Xmake too; a transient
x.org timeout hit libX11 once. The corpus workflow now resets the shallow
xmake-repo clone to the tip so Xmake's own `git pull` cannot fail with
"refusing to merge unrelated histories" (that invalidated one whole run).

Still not equivalent, with measured causes:

- `xmake-template`: its build script imports Xmake's internal modules
  (`cfg.triple` -> `core.project.config`); that is emulating Xmake itself.
- `ttp`: `add_requires("tbox dev")` is a git-branch version; Xmake cannot
  build the pinned tbox either (`both-fail`). luamake now reports
  `cannot resolve package tbox (dev, *)` instead of crashing.
- `AmelieHeinrich_Termina`: Xmake also fails (GLFW/GL headers in the
  runner), so it is an environment result, not a LuaMake verdict.
- `fantasy-peak_frpc`: boost through `b2.install` (now implemented; needs
  a campaign round to confirm).

## Pending

1. Corpus round on the current commit, then the final full 30-project
   campaign on one commit (`shards=4`, no `only`).
2. Merge G7 once its CI is green, then re-run the four contract modalities.
3. Native distribution job (`tools/dist_native_check.sh`): it now demands
   interaction, expected marker, exit code 0, restored termios and low idle
   CPU from the six apps, so it stays red until G7 is merged. It also
   installs/uninstalls with the artifact's own `dist.lua` (host Lua needed
   for those two operations only) and checks explicit AOT next to
   `luanc-run`.
4. Final docs: matrix, external-projects, distribution, CHANGELOG, README,
   PR #1 body, and the G11 checkpoint.
