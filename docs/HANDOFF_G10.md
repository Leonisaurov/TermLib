# G10 handoff

Read this first, then `docs/G10_STATE.md` (the G10.0 consolidation record) and
the LuaNC-side `compiler/HANDOFF.md`.

## Where things are

- TermLib `main`: the G9-Final checkpoint (`2f56c16`).
- LuaNC worktree: `../TermLib-luanc`, branch `feat/lua-native-compiler` at
  the G5 checkpoint `34a754e`. Its uncommitted vendored LuaMake changes
  belong to the compiler agent and were never touched.
- Integration worktree: branch `integration/g10-luanc`, a merge of
  `34a754e` into `main` plus the G10 commits. Nothing is merged into `main`
  yet; the branch is the reviewable artifact.

## What G10 delivered

- LuaNC integrated as 183 added files with a clean merge.
- An explicit LuaNC backend in LuaMake (structured argv, detection,
  optimization/mode/root flags, per-target override, manifest builds) and a
  self re-exec runner for Lua subprocesses on a native LuaMake.
- The full LuaMake contract run four ways: conventional, native, native with
  the LuaNC backend, native with every Lua interpreter masked. 22/22 with the
  LuaNC backend; the plain native run fails only the two checks that need a
  run-time `require` search path (L-007).
- All six TermLib applications compile natively and render on a real PTY;
  none exits on a key yet because the native runtime does not block on
  `io.stdin:read(1)`. Recorded with evidence in `docs/G10_NATIVE_APPS.md`.
- Security audit (`docs/G10_SECURITY_AUDIT.md`), integration CI
  (`.github/workflows/g10.yml`), and the package/corpus fixes listed in the
  branch log.
- Final branch CI at `489aecf`: matrix run **50725430426** (six Lua families,
  Studio E2E, real terminals, ARM64 glibc and Bionic) and G10 integration run
  **50725426766**, both green.

## Open, with the exact next step

- LuaNC runtime: make `io.stdin:read(n)` block on a terminal descriptor
  (the native TUIs spin today). Then re-run `tools/g10_native_apps.lua`.
- LuaNC runtime: optional `package.path` search in dynamic mode (L-007) to
  close the last two native contract checks.
- Corpus: after the URL/hash fix, re-run the affected projects and refresh
  the G10 equivalence count in `docs/external-projects.md`.
- Studio: the first-run flake under load is being researched by ten
  sequential E2E runs in CI; no cause is attributed yet.

## Resume

```sh
git worktree list
git -C <integration worktree> log --oneline -10
lua tests/run.lua
lua tests/luanc_contract.lua
lua5.4 tools/g10_native_contract.lua
lua5.4 tools/g10_native_apps.lua
```
