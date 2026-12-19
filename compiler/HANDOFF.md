# Handoff

Read this first if you continue the work in a new session.

## Where things are

- Repository worktree: `../TermLib-luanc` (sibling of the main TermLib
  checkout), branch `feat/lua-native-compiler`.
- The main TermLib agent works in the original checkout; never touch its
  working tree, branches or uncommitted changes. This branch was created
  from `main` at commit `5e7f566` and is independent.
- Project root: `compiler/`. Read `README.md`, `STATUS.md`,
  `ROADMAP.md` and `ARCHITECTURE.md` before changing code.
- Decisions: `docs/decisions.md` (D-###). Limitations:
  `docs/limitations.md` (L-###). Contracts: `docs/contracts.md`.
  Research: `docs/research.md`.

## Environment

- Lua hosts available locally: `lua` (5.5.1), `lua5.4`, `lua5.5`,
  `luajit`. The compiler must stay compatible with 5.1-5.5 hosts.
- C toolchains: `gcc`, `clang`, `make`.
- Target language of the compiler: Lua 5.4 semantics.
- Prefer `TMPDIR=/tmp/opencode` for local builds.
- `LUANC_OPTIMIZE` selects the optimization level of the test runners,
  `LUANC_GCSTRESS=N` forces a full GC every N allocations (root bugs),
  `LUANC_RUNTIME_DIR` overrides the C runtime location.
- Heavy work (full architecture matrix, QEMU, sanitizer campaigns,
  long fuzzing) belongs to CI, not the local machine: no QEMU locally.

## Commands

```sh
cd ../TermLib-luanc
lua5.4 compiler/tests/run_tests.lua            # unit tests
TMPDIR=/tmp/opencode lua5.4 compiler/tests/run_differential.lua
lua5.4 compiler/tools/luanc.lua compile compiler/examples/hello.lua -o /tmp/opencode/hello
lua5.4 compiler/tools/luanc.lua compile compiler/examples/hello.lua --emit=ir
lua5.4 compiler/tools/luanc.lua compile compiler/examples/hello.lua --emit=c --explain
```

CI: `.github/workflows/luanc.yml` runs on pushes to this branch and on PRs
touching `compiler/**`. Cross runs use `CC=aarch64-linux-gnu-gcc` and
`LUANC_RUNNER="qemu-aarch64 -L /usr/aarch64-linux-gnu"`.

## State of the implementation

NC1 (frontend) and NC2 (first native backend) are done for the implemented
subset; NC3, NC4, NC5, NC6 and NC7 are partial; NC8 is planned (see
ROADMAP.md). The differential corpus is the compatibility oracle: add a
program to `compiler/tests/differential/` before/with every semantic fix.

## Next steps, in order

1. Push the branch and read the CI results; fix what fails there before
   claiming any cross-platform result.
2. NC4 continuation: manifests for dynamic modules, project configuration,
   separate compilation and an incremental link cache. Use luamake's
   package system, do not build a second one.
3. Runtime completeness needed by real applications: coroutines, weak
   tables, io file handles, `load`.
4. NC5: DCE, then type-driven specialization with `--explain` as the
   feedback loop.
5. Keep `STATUS.md` and `ROADMAP.md` current at every checkpoint and commit
   small verified steps.
