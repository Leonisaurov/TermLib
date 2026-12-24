# The external corpus

Real LÖVE games, unmodified, used to check LOVE Native against code that was
not written for it.  Each project is pinned by commit; its licence and
provenance stay with the project (nothing is vendored into this repository).

Run one locally (the engine must already be built):

```sh
git clone --depth 1 https://github.com/piXelicidio/locas-ants.git /tmp/locas-ants
git -C /tmp/locas-ants checkout 33833d6174416d1504d6fc74e49b44d1401d1bff
compiler/interop/love/love_native_corpus.sh \
  build/love compiler/interop/love/love-11.5 build/love corpus-work /tmp/locas-ants
```

In CI the LÖVE Native job clones the pinned project and runs the same script.

Prefer a virtual display at least as large as the game's window:
locas-ants asks for 1280x720, and on a local 800x600 Xvfb both conventional
LÖVE and LOVE Native exited without mapping a window (a 1280x800 display
works).  The same failure in both engines is an environment result, not a
Native difference.

## Results

| Project | Commit | Licence | Compiles | Runs |
| --- | --- | --- | --- | --- |
| piXelicidio/locas-ants | 33833d6 | MIT | yes (39 modules, 25 game) | yes: window, 28k-colour frame, clean exit |
| whyboris/Gravity-Wars | e66964f | MIT | yes (21 modules, 7 game) | yes: window, frame, clean exit, no run-time compilation |
| noooway/love2d_arkanoid_tutorial (3-17_Packaging) | a45067a | MIT | yes (44 modules, 30 game) | boots to LÖVE's error screen: the game targets LÖVE 0.9 (`newSource` with one argument), and fails the same way under conventional LÖVE 11.5 |
| lilybeevee/bab-be-u | bc707d9 | (see the project) | no: requires LuaJIT's `ffi` (`lib/discordRPC.lua`), a LuaJIT extension LuaNC does not provide |
| a327ex/SNKRX | 6b93a64 | MIT | no: requires LuaJIT's `ffi` (`engine/external/clipper.lua`), a LuaJIT extension LuaNC does not provide; it runs under conventional LOVE, which ships LuaJIT |

"Compiles" means the AOT registry generator and the LuaNC compiler accept
every module; "runs" means the engine executes it with no run-time
compilation and exits cleanly.  A game that fails for its own reasons is a
result too: the same failure is checked under conventional LÖVE.

## What the corpus found

- A require name is not a file path: `libs.suit` is `libs/suit/init.lua`,
  `levels/sequence` and `levels.sequence` are one file.  The registry now
  registers every name a module can be required by, and the compiler
  compiles the file once (the second name aliases the same unit).
- Games start from their own directory, so the assets are where the game
  expects them; the executable carries the code.
