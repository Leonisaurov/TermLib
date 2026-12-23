# G14 state

Work branch `integration/g10-luanc`, pull request #1. Nothing is merged into
`main` and no release is published without the owner's authorization.

## G14.0 - Reconciliation of the four fronts

Observed at the start of the round (`git fetch origin`, `gh run list`). The
newest consolidated checkpoint is used, never an agent's moving tip.

| Front | Branch | Head observed | Consolidated revision | Own CI at observation | Category |
| --- | --- | --- | --- | --- | --- |
| LuaNC | `feat/lua-native-compiler` | `8c9ed1e` (G11) | **`ab920b2`** - last fully green | `ab920b2`: luanc 51310743211 + matrix 51310743105 green; tip `8c9ed1e`: luanc 51379916800 red, matrix green | consolidated, merged (`d560842`); the tip is not chased |
| Interop | `feat/luanc-interop` | `e2a904b` | none green at observation | tip runs queued/in progress; earlier tips red | experimental candidate, not incorporated |
| Quality Lab | `feat/quality-lab` | `7fcfb53` (Q7) | **Q7** consolidated | Q8 in preparation | independent gate |
| TermLib | `integration/g10-luanc` | this branch | G13 as the integration base | CI per head | integration base |

Validated checkpoints and candidates are different things: `ab920b2` and Q7
are validated, the Interop tip and the post-`ab920b2` LuaNC work are
experimental candidates, and a tip whose own CI is red is not a checkpoint.

## G14.1 - Convergence with LuaNC G11

- Merged the consolidated G11 checkpoint `ab920b2` (DYNABI 5) as `d560842`.
  One conflict, `luanc_rt.c`: G11 wraps loaded chunks in the compiler
  (`--load-chunk`), so the local shebang handling is obsolete and the owner's
  version wins; the local sibling-compiler discovery (`lnc_compiler_path`) is
  kept.
- The runtime and every module are rebuilt from the merged sources by the
  native contract job (DYNABI 5 is compiled in, never mixed with an old
  module).
- Local evidence after the merge: TermLib suite 726/726; `luanc_rt.c` and
  `luanc_lib.c` compile with `cc -fsyntax-only`; the full native contract
  build was killed by the local memory guard at 2G, so it runs in GitHub
  Actions (the restriction on heavy local compiles applies).
- The compiler's object cache (G11) is the incremental lever: the contract and
  application jobs reuse it inside a run; measuring the gain is a CI
  experiment, not a local one.

## G14.2 - Real LOVE Native integration

- The Interop front implemented the LuaMake surface `init`, `check`, `build`,
  `run` and `package` (`compiler/interop/LUAMAKE_LOVE.md`: `luamake init
  --template love-native`, then build/run/package, calling
  `tools/love_aot.lua`, `love/love_native_build.sh` and
  `package_love_native.sh`).
- At observation time the Interop tip had no green checkpoint, so nothing is
  incorporated: importing a red runtime would put two divergent runtimes in
  the tree. The integration point is explicit and the LuaMake front-end
  (`luamake love check`) already validates their real example manifests.
- When a green Interop checkpoint exists: merge its `compiler/interop` tree,
  make `build`/`run`/`package` call its tools instead of reimplementing them,
  and run the target walkthrough (init from the `love-native` template,
  compile with LuaNC, link the authentic engine, run from its own distribution
  directory, package assets and dependencies). It stays experimental and
  opt-in until independent validation.

## G14.3 - Studio and the development experience

Done: persistent conventional/LuaNC backend choice (`18b2ce5`), compiler
diagnostics with `file:line` (existing), build/run/cancel (existing), symbols
outline of the current file (`4f1caf6`, palette `symbols`, 4 unit tests).

Pending: LOVE Native project discovery (needs G14.2), a build progress
indicator beyond the output panel title, and the advanced search roadmap
items. `tests/studio_e2e.py` covers the PTY flow; the palette, the backend
toggle and the symbols outline are unit-tested only, and QA-021's
context-dependent assertion stays in the E2E.

## G14.4 - Xmake compatibility

Pending corpus projects and their classification (G12 campaign: 24/30
equivalent): raylib-xmake-starter (libxcb source build needs `python3-xcbgen`
while the Xmake side used cached packages - environment-dependent),
benchbox and xmake-template (they use Xmake's internal modules - a Xmake
internal dependency, not a general LuaMake gap), AmelieHeinrich_Termina and
ttp (both sides fail), pybind11_xmake (LuaMake built it, Xmake failed).
Priority is a general capability over a per-project exception, and the next
run must be a symmetric campaign in Actions.

## G14.5 - Distribution preparation

`docs/distribution.md` now separates the six tracks and their guarantees:
TermLib conventional, LuaMake conventional, TermLib Native, LuaNC, Interop
SDK and LOVE Native. The conventional candidates were rebuilt and verified at
their commit (`G13_STATE.md`, G13.8) and the native candidate must be rebuilt
at the merged head in CI. Nothing is published, and one component's approval
is never the ecosystem's.
