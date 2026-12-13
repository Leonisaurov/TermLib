# Handoff G6

Persistent state for generation 6. Updated after every verifiable unit of
work. The source of truth for the handoff; a continuation prompt may be
older than this file.

## Current state

- Start: `8159584` (G5 final relay), clean tree, branch `main`.
- Active milestone: G6-A (baseline) then G6-E (indexed editor).
- Checkpoints: `checkpoints/termlib-gen5-relay2.tar.gz`, 222 files,
  SHA-256 `0527364d08004cf60c25582ea7d46abe3d7e715477e42067a67c8cc0f34ce79f`
  (verified against its `.sha256` manifest).

## G6-A baseline reproduced (this session)

| Check | Result |
| --- | --- |
| Six interpreter families (5.1.5, 5.2.4, 5.3.6 built; 5.4.9, 5.5.1 system; LuaJIT) | 328 passed, 0 failed each |
| ARM64 Linux glibc under QEMU (Lua 5.3.6) | 328 passed, 0 failed |
| Android ARM64 Bionic under QEMU (NDK Lua 5.4.9) | 328 passed, 0 failed |
| Real PTY scenarios | 4 passed |

Pending in G6-A: differential corpus, external corpus builds, distribution
check, recorded baseline benchmark.

## Environment notes

- Host RAM is tight (Firefox uses several GB); `tcr` refuses to start when
  free RAM is below its threshold. Small builds run directly.
- 8 CPUs, Linux x86_64.
- Interpreters: `build/interpreters/lua-5.{1,2,3}.6` trees,
  `/usr/bin/lua5.4`, `lua5.5`, `luajit`.
- ARM64: `build/toolchains/arm64/root`, `build/arm64/bin/lua`.
- Android: `build/android/bin/lua` (qemu-aarch64 wrapper).
- Xmake reference: `build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64`,
  `build/xmake-home`.
- External corpus: `build/corpus/external-g5/<name>`,
  results `build/corpus/g5/results.lua`, cache `build/corpus/g5-cache`.

## Decisions

- Keep G5 (`8159584`) as the stable baseline; all G6 work happens as small
  commits on top, with checkpoints before risky milestones.
- The Editor will keep its public API (line/grapheme coordinates) while its
  storage becomes `document.indexed()`; conversions between grapheme
  columns and byte offsets are explicit helpers.

## Next concrete action

1. Finish G6-A: differential corpus, external corpus, distribution check.
2. G6-E: migrate the Editor storage to `document.indexed()` with
   checkpoint/restore undo, then fuzz and benchmark it.
