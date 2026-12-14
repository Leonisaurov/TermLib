# Handoff G7

Persistent state for generation 7. Updated after every verifiable unit of
work. This file is the source of truth for the relay; a continuation prompt
may be older than this file.

## Current state

- Start: `fb4799c` (G6 final checkpoint re-frozen over the audited candidate
  `81a9fda`), clean tree, branch `main`.
- HEAD when the checkpoint was frozen: `a1322f4` (this docs commit records
  the checkpoint afterwards; the archive cannot contain its own hash).
- Checkpoint: `checkpoints/termlib-gen7-final.tar.gz`, 258 files (source
  only), SHA-256
  `c4c353ca5a1afffdad11953577f3868de811e5052d4748141b4403654a9dfd3b`,
  manifest `termlib-gen7-final.manifest`, created by
  `tools/checkpoint.sh termlib-gen7-final`, restored into an isolated
  directory and executed there: **455 passed, 0 failed, 0 skipped**.
- Baseline reproduced at the start of G7: **390 passed, 0 failed, 0 skipped**
  on Lua 5.1.5, 5.2.4, 5.3.6, 5.4.9, 5.5.1 and LuaJIT (the 5.1/5.2/5.3
  interpreters are built locally under `build/interpreters/`).
- Current suite: **455 passed, 0 failed, 0 skipped** on the six interpreter
  families at the final tree.
- Checkpoint inherited: `checkpoints/termlib-gen6-final.tar.gz`, SHA-256
  `0faf87454eb13b2897473e9d14e93b43b5259afad5b6c63b5d134f097f5094f9`,
  manifest `termlib-gen6-final.manifest`; the archive hash, the manifest
  count (253 files) and the member hashes were re-verified at the start of G7.
- Active milestone: continuous G7 work; see the table below.

## Inherited findings from the G6 audit (closed in G7)

- The final checkpoint archive contains build outputs although the handoff
  and `checkpoints/README.md` said "source only": corrected in the docs.
- `docs/testing.md` still described the editor as line-based and claimed
  there was no soak test: corrected (G6-E is done, the soaks exist).
- Test totals in `docs/testing.md` and `docs/HANDOFF_G6.md` were a mix of
  generations: the current total is 390 and historical rows are labelled.

## G7 milestones

| ID | Milestone | State |
| --- | --- | --- |
| G7-A | Recovery: checkpoint, diff `81a9fda..fb4799c`, 390 tests, docs | done |
| G7-L | Content-addressed object cache for luamake | local cache audited (3 rounds); portable preprocessed key and remote protocol pending |
| G7-SDK | External extension APIs (TermLib and luamake) | TermLib registry + luamake manifests done, examples verified against an installed rock; full packaged-install matrix pending |
| G7-B | Clang C++ modules backend and build rules | pending |
| G7-X | Xmake corpus recovery and extension | corpus recovered (13/14); 30-project expansion pending |
| G7-P | Package SDK and local demo repository | demo repository + consumer done; SDK surface and security matrix partial |
| G7-T | TermLib framework SDK | lifecycle ownership + transactions done; components pending |
| G7-D | Document engine | transactions done; multi-cursor atomicity/folds/markers pending |
| G7-R | Rendering, terminal protocols, accessibility | pending |
| G7-I | Studio extensibility and LSP assertions | LSP definition assertion done; panels/session restore pending |
| G7-Apps | Two new independent applications | pending |
| G7-Q | Soak, benchmarks, audit | continuous; object-cache soak and benchmarks recorded |
| G7-Dist | Distribution candidates | rockspec regenerated; release candidates pending |

## Decisions

- Keep G6 (`fb4799c`) as the baseline; every G7 change is a small commit on
  top with the suite passing on the three host interpreters before commit.
- The object cache is opt-in per project (`objcache = true` or `--objcache`)
  until its adversarial suite is complete; a cache that cannot prove a key
  never reuses an artifact.
- Fast hashes (32-bit rolling) are only for path selection and change
  detection; a 128-bit four-lane digest summarizes identity inputs by
  default, and SHA-256 (the cryptographic mode) guards entry identity and
  artifact integrity.

## Progress log

- G7-A: HEAD/tree/checkpoint verified, `81a9fda..fb4799c` diff reviewed (docs
  and checkpoint metadata only), 390 tests reproduced on the six interpreter
  families, inherited documentation findings corrected. Studio PTY E2E and
  the four PTY scenarios pass; LSP definition navigation is now asserted by
  `tests/lsp_real.lua` (it points at the declaration) against the installed
  lua-language-server.
- G7-D1: `Document:transaction(fn)` on the indexed document: one grouped
  undo step per call, rollback (and history cleanup) when `fn` raises, nested
  transactions as savepoints. Covered in `tests/test_document.lua`.
- G7-L1: object cache (`luamake/objcache.lua`), build integration behind
  `--objcache`, `luamake cache` inspection commands, and
  `tests/test_objcache.lua` (identity, roundtrip, corruption, forged hashes,
  concurrency, budget, header/flag invalidation, clean-tree reuse). Fixed
  `Project:path()` for absolute paths (system headers were hashed as
  `<missing>`). Suite: 410 passed, 0 failed on Lua 5.1/5.2/5.3/5.4/5.5/LuaJIT.
- G7-L2: object-cache scenarios in the build soak (warm reuse after a wiped
  tree, corrupt entry recovery, concurrent builds sharing one cache) and a
  warm/cold benchmark row; recorded in docs/benchmarks.md.
- G7-X1: external corpus re-run at the G7 tree (with the documented
  `LUAMAKE_XMAKE_REPO` and `LUAMAKE_PREFER_SYSTEM=1` environment): Xmake
  14/14, luamake 13/14, 13 equivalent-build; `xmake-template` stays
  incompatible (C++ modules + git package built by Xmake). Two projects that
  failed without the environment hooks were not regressions.
- G7-L3: adversarial audit of the cache (critico, mode B) returned RECHAZAR
  with C1-C9. Fixed: identity inputs now use a 128-bit digest by default
  (SHA-256 in verify mode); depfile make-escaping (spaces, `$$`); every reuse
  recomputes the real closure with the compiler (`-M`) before restoring, so
  stale depfiles, shadowing headers and system-header changes cannot hit;
  debug builds include the project root and preprocessing environment
  variables are part of the identity; sha256 mode requires an integrity
  digest; temporary entry names are unique per process; memoized digests are
  dropped after a generator runs. Residual, documented: integrity is not
  authenticity (a writer able to rewrite data and metadata can forge an
  entry), and the 128-bit digest is not cryptographic.
- G7-L4: audit rounds 2 and 3: generated-header guard (`generator_pending`),
  store-side replacement of invalid entries (readers never delete), dry-run
  never scans, and the missing-depfile entry can now be replaced. The
  remaining findings of round 3 are closed; one low-severity finding was
  fixed with a regression.
- G7-T1: widget ownership (`Widget:own`, deterministic release in reverse
  order, idempotent detach, `destroy`, `clear(true)`), `CommandPalette`
  widget and `Document:transaction` (see G7-D1). Suite: 455 passed.
- G7-SDK1: `termlib.plugin` (dependency-ordered registry with version
  constraints, lifecycle, dependent protection, dispose) and
  `luamake.extension` manifests (validated at project load, providers and
  cycles included), with external examples under `examples/extensions/`.
  Verified against an installed rock from an unrelated directory.

## Blocks

- Termux: device reachable through `tx`, but no Lua interpreter is installed
  and `pkg install` is blocked by a stale/concurrent termux-nix lock held by an
  earlier session's `pkg install nano`. Left alone (killing it could corrupt
  the device's Nix environment). See `docs/portability.md`.
- Cross-architecture matrix: prepared in `.github/workflows/matrix.yml`,
  not executed; QEMU is never run on this host.
- Clang C++ modules backend, the 30-project corpus expansion, new
  applications and the remote object cache remain open (see
  `docs/pending.md`).

## Next concrete action

1. Finish and audit the object-cache milestone (G7-L), including its
   adversarial tests and `luamake cache` inspection commands.
2. Then the external extension API milestone (G7-SDK).
