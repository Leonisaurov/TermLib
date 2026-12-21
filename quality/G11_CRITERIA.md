# G11/G12 criteria review (independent)

What the quality lab reuses from the product, and whether its acceptance
criteria are sufficient. Commands run from the selected product tree
(`PRODUCT_ROOT`, default: the consolidated integration tip).

## Reused product gates

| Check | Command | Criteria in the product test | Verdict |
| --- | --- | --- | --- |
| Four contract modalities | `lua5.4 tools/g10_native_contract.lua` | conventional, native, native with the LuaNC backend, native with every Lua interpreter masked; each must run **exactly 22 checks, 0 FAIL, exit 0** | Sufficient for LuaMake behaviour: the exact count forbids silently skipped checks and there is no tolerated failure. |
| Native distribution | `sh tools/dist_native_check.sh` | artifact built, extracted outside the tree, installed into a clean prefix, relocated, used as the only toolchain (interpreter shims), C and Lua projects, packages, `luanc-run`, six apps drawn on a PTY, uninstall back to empty | Strong: interpreter masking is a real AOT criterion, not a symbol check. Two documented limits below. |
| Studio end-to-end | `python3 tests/studio_e2e.py` | real PTY, global search, quit latency, screen facts | Adequate for Studio; the intermittent Ctrl-Q exit was a race, fixed in G11. The product CI keeps the ten-run repeat as *research* (`continue-on-error`), the lab runs one as a gate. |
| TermLib suite | `lua5.4 tests/run.lua` | unit and integration tests, including `test_package` (G12 resolver: reconsideration, fallback, unresolvable conflict), `test_objcache`, `test_native`, `test_luanc_backend`, `test_corpus` | Broad; a PASS is necessary, not sufficient: the suite runs under PUC Lua, not only under the native LuaNC. |
| Real terminals | `sh tests/terminals.sh` | tmux, kitty, foot | Adequate for terminal coverage on x86-64. |
| Soaks | `lua5.4 tests/soak_luamake.lua 30`, `tests/soak.lua 30` | bounded randomized builds | Adequate as a smoke; the seeds are the product's. |

## Gaps in the product criteria and how the lab closes them

1. **Application termination is explicitly not part of `dist_native_check`**
   (it prints a non-terminating app instead of hiding it). The lab's
   `quality/apps/pty_audit.py` asserts exit and termios restoration, and the
   deep profile runs LuaNC's `pty_apps.py` for the six apps, which checks
   quit, exit code 0, termios and idle CPU.
2. **Persistence** is a G11.3 gap for the five non-Studio apps; LuaNC's PTY
   suite covers Notes save/reopen and the controlled missing-file errors of
   Log Viewer and DB Explorer. The rest stays a documented gap.
3. **Incremental builds** are checked by the contract (behaviour) but not by
   counting compiler invocations; the lab's LuaMake audit does count them
   with a logging `cc` shim (no-op = 0 calls, one object per changed source).
4. **Equivalence with the reference interpreter** for the apps is checked by
   facts, not by byte-identical screens: both runs must satisfy the same
   assertions. Pixel parity is not measured.
5. **Cross-platform**: ARM64, Bionic and Windows are covered only by the
   product's `matrix.yml` (QEMU in CI); the lab runs Ubuntu x86-64.

## Not verified here

- Visual parity of the six apps (no screenshot comparison).
- Package resolution against remote repositories (only local fixtures).
- The LOVE/Interop SDK until a verifiable checkpoint is published.
