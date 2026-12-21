# G12: the alpha candidate

Continues G11-Final (`5bb169d`) on `integration/g10-luanc`, PR #1. Nothing is
merged to `main` and no release is published.

## G12.0 - reconciliation

| Agent | Ref | Action |
| --- | --- | --- |
| LuaNC | `beba6cf` (G7 checkpoint, branch tip) | G7 already merged in G11 (`1924881`); no G8 checkpoint is published yet, so nothing newer is merged. Its worktree is untouched (it has staged CI edits of its own). |
| Quality Lab | `eeb19f9` (`feat/quality-lab`) | Read only: its audit reports and FINDINGS are consumed, its worktree is untouched. |
| Interop | `origin/feat/luanc-interop` `4921b3a` | No worktree exists in this session; nothing is modified and no dependency on its experimental SDK is introduced. |

Conventional Lua and LuaJIT remain the default backends
(`--lua-backend=lua|luajit|luanc`, per-target `set_lua_backend`).

## G12.1 - dependency resolution

The resolver was a single DFS that could settle for a worse candidate when a
later constraint conflicted with an already selected package (benchbox's
sol2/lua case). It is now a bounded repair loop:

1. an attempt searches the graph as before;
2. every constraint that conflicts with an already selected package is
   recorded (name and the full requirement intersection);
3. those constraints become *seeded* constraints of the next attempt, so the
   package is resolved under the complete intersection from the start;
4. up to 8 attempts, deterministic (names sorted); if the preferred
   constraints cannot all be met, the last complete solution is kept with a
   warning instead of failing.

No sol2 or corpus-specific exception. Unit tests cover the reconsideration
(`alpha 2.0` chosen over `alpha 3.0` after a later `alpha 2.0` requirement)
and the unsatisfiable fallback. Lockfiles keep the resolved versions and
source hashes; the failure message still lists missing packages, candidate
errors and version conflicts.

## G12.2 - reproducible Xmake compatibility

- The reference Xmake is the fixed 3.1.3 bundle.
- `xmake-repo` is pinned by commit (`xmake_repo_commit` input, default
  `a37cfc7`); since Xmake pulls the repository itself, `origin` points at the
  checkout so the pull cannot move the pin.
- The runner image is `ubuntu-latest`, not pinned: the reference Xmake bundle
  needs the newest glibc (it failed on `ubuntu-24.04` with `GLIBC_2.43 not
  found`). The image is visible in every run.
- GL/X11/xcb development headers are installed; `LUAMAKE_XMAKE` points at the
  reference Xmake so recipes that legitimately delegate their build to it can
  run. That is package interoperability, not a native implementation.

Campaign results are in `external-projects.md` (G12 section). The campaign on
`7442ba9` (run 50900045002, four shards, the 30 pinned repositories with the
pinned package repository) reached **24 equivalent, 25 LuaMake-built, 27
Xmake-buildable**: the partial-version fix made `yig_GMU-CS425` equivalent.

Still not equivalent, with measured causes: `benchbox` (Boost's cmake path
uses xmake-repo's private `cmake.install` helper), `xmake-template` (the
project imports Xmake's internal modules), `raylib-xmake-starter` (the libxcb
source build), `AmelieHeinrich_Termina` and `ttp` (both sides fail), and
`pybind11_xmake` (divergent: LuaMake built it, Xmake failed). This is the
line between public Xmake compatibility and depending on Xmake's own
implementation; it is documented in `xmake-compatibility.md`, not chased by
reimplementing Xmake.

## G12.3 - application tests

`compiler/tests/pty_apps.py` was extended (on top of G7's interactive suite):

- Notes receives real unicode input (after a mouse click focuses the
  editor), loads a plugin from `NOTES_DIR` that registers an F12 command
  (configuration + plugin contract), saves, and the saved note must contain
  the unicode text; the note is reopened.
- The rendered text of each app is normalized (ANSI, work directory, note
  timestamps) and compared between the reference interpreter and the native
  executable. The dashboard is excluded: its clock and spinner change every
  run.
- Studio's start marker is the Files panel (the editor renders no product
  title), verified against the interpreted app.

The six reference scenarios pass locally; the native side and the visual
comparison run in the `luanc` workflow.

## G12.4 - self-sufficient distribution

The native artifact now carries `bin/luamake-native-install`, a small POSIX C
program (`tools/native_install.c`) built with the distribution. It installs an
unpacked tree into a prefix (skipping `MANIFEST.sha256`, keeping `bin/` and
`apps/` executable), writes the installed manifest, and uninstalls exactly
that manifest plus the empty directories, never above the prefix.

`tools/dist_native_check.sh` installs with that binary, repairs a damaged
prefix by reinstalling, deletes the unpacked tree, relocates the prefix, and
uninstalls with the relocated prefix's own binary - all with every Lua
interpreter masked. No interpreter takes part in install or uninstall. The
Lua equivalent remains in `share/luamake-native/dist.lua` as an alternative.
Verified by the native-distribution job of g10 run 50900015684 (success).

Real external requirements: a C compiler and the target's C headers to build
new programs (static or dynamic compilation emits C), and nothing else to run
the installed stack. A true cross-version upgrade is not exercised (one
artifact version exists); reinstall over a damaged prefix stands in for it.

## G12.5 - CI stability

| Flake | Classification | Action |
| --- | --- | --- |
| Build soak, Lua 5.5: "interrupted build leaves nothing behind" (`orphan processes: 17363`) | harness timing | the orphan check now waits up to 5 s for the killed children; a really stuck child still fails |
| Termux apt sync (`File has unexpected size ... Mirror sync in progress?`) | environment | nothing to fix in the product; the sibling matrix run passed |
| Studio final Ctrl-Q (`code None`) | product/test race | fixed in G11: the PTY reaches EOF before the LSP shutdown; the test now waits (bounded) |
| Reference Xmake on ubuntu-24.04 (`GLIBC_2.43`) | environment | runner back to `ubuntu-latest` |

No retry hides a reproducible failure: every wait is bounded and a real hang
still fails.

## G12.6 - user experience

`docs/getting-started.md` (linked from the README) covers: conventional
install, TermLib Native install, a Lua project, compiling to machine code,
dependencies and packages, running applications with Studio, selecting the
LuaNC backend explicitly, strict AOT vs Native Dynamic, and migrating an
Xmake-compatible project.

## G12.7 - alpha preparation

- The distribution CI jobs upload the conventional and native candidates as
  run artifacts with their checksums.
- QA-001 (fixed on this branch, `05ee4eb`) is still missing from the LuaNC
  branch; it can be cherry-picked there.
- PR #1 is updated. Merge recommendation: see the PR body - the branch is
  technically mergeable and green on the mandatory gates, but LuaNC's G8 and
  the remaining corpus causes make it an alpha, not a stable release.
- LÖVE support is experimental and is not a blocker here.
