# Revision matrix (Q0)

Every audit statement refers to a commit in this table, never to a branch tip
that may have moved. `PINS` holds the same pins in short form.

## Revisions

| Revision | Commit | Tree | What it is |
| --- | --- | --- | --- |
| TermLib main (current) | `e56c1ec` | TermLib, LuaMake | current `origin/main` |
| TermLib G9-Final | `2f56c16` | TermLib, LuaMake | base of `feat/quality-lab`; product code identical to `e56c1ec` (delta: docs + corpus manifest) |
| Integration G10 | `7226f04` | TermLib + LuaNC | `integration/g10-luanc`, G6 merged; used for the native LuaMake contract |
| LuaNC G6 (current) | `82073ee` | LuaNC | tip of `feat/lua-native-compiler` when audited |
| LuaNC G5 | `34a754e` | LuaNC | previous checkpoint, kept for regression comparison |
| G10 checkpoint | `c9b8338` | TermLib + LuaNC | historical integration record |

## Configurations

| Front | Revisions | Platform | Configuration |
| --- | --- | --- | --- |
| Differential corpus | LuaNC G5, G6 | Linux x86-64, host | `-O0`, `-O1`, `-O2`, `-O1` + `LUANC_GCSTRESS=50`; oracle PUC Lua 5.4.9 |
| Inherited findings | LuaNC G6 | same | `-O1` per case; QA-003 repeated 5..20x and 50x on the corpus binary |
| Official suite | LuaNC G6 | same | adapted `lua-5.4.9-tests`, `-O1`, default file set |
| Native audit | LuaNC G6 | same | gcc 16.2.1 and clang 23.1.7; strict AOT and Native Dynamic |
| Security audit | LuaNC G6 + TermLib `50a1233` | same | dynamic cache, data/script loading, CLI secrets |
| LuaMake audit | TermLib `50a1233`, LuaNC G6 | same | gcc; xmake differential only in CI (xmake 3.1.3) |
| Fuzz | LuaNC G5 (earlier campaigns) | same | seeded valid/invalid generators |

`50a1233` is the quality branch tip at the time: main `2f56c16` plus
`quality/` only, so product code equals `2f56c16`/`e56c1ec`.

## Platform notes

- Host: Linux x86-64, 8 cores, 6 GB RAM; gcc 16.2.1, clang 23.1.7, PUC Lua
  5.4.9, LuaJIT 2.1.
- ARM64/Bionic and Windows runs are CI-only (never QEMU on the host).
- No `xmake` on the host: the Xmake differential runs in the deep CI profile.
