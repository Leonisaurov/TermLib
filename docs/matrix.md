# G8 verification matrix

Every row is executed unless it says otherwise. Results are associated with
the commits they were produced on; the tree keeps moving, so a row is only as
fresh as its commit. PASS means the command ran and succeeded here; SKIP and
NOT RUN are never counted as PASS.

## Core matrix

| Item | Status | Evidence | Commit |
| --- | --- | --- | --- |
| Lua 5.1.5 | PASS | `tests/run.lua` -> 618 passed, 0 failed | `c5be6d2` (final matrix) |
| Lua 5.2.4 | PASS | 618 passed | `c5be6d2` |
| Lua 5.3.6 | PASS | 618 passed | `c5be6d2` |
| Lua 5.4.9 | PASS | 618 passed | `c5be6d2` |
| Lua 5.5.1 | PASS | 618 passed | `c5be6d2` |
| LuaJIT 2.1 | PASS | 618 passed | `c5be6d2` |

The matrix was re-run once more after the last code change (the EPERM lock
fix, `1a630fb`); its result is appended when it finishes. Every earlier row
stays attributed to the commit it ran on.
| Unicode 15.1.0 official | PASS | 1187 conformance cases inside the suite | `028e693` |
| PTY scenarios | PASS | `python3 tests/pty_test.py`: 4/4 on re-run | `1cdd129` |
| Studio E2E (real PTY) | PASS | `python3 tests/studio_e2e.py` on re-run | `a3cd712` |

Intermittent, recorded not hidden: the Studio-based PTY/E2E stages failed
twice on the exit step ("alternate screen was not left", exit code not seen)
under concurrent load and passed on every re-run. clangd and
lua-language-server are installed and Studio shuts them down on quit, which
is one hypothesis for a slow exit; it was not proven, so no cause is claimed
and no timing was tuned blindly.
| LSP | PARTIAL | definition navigation exercised manually only | - |
| Fuzz campaign | NOT RUN this session | last recorded campaign belongs to an earlier generation | - |
| Soak campaigns | NOT RUN this session | `tests/soak.lua`, `tests/soak_luamake.lua` exist; G7 numbers only | - |
| DB Explorer independent | PASS | installed-prefix PTY run (G8-Apps1-independence) | `1629736` |
| Log Viewer independent | PASS | installed-prefix PTY run, `LUA_PATH=PREFIX/lib` | `de28d98` |
| Local package repository | PASS | `examples/repository/demo.lua`: 12 steps, 0 failed | `f93b8b6` + fixes `028e693` |
| Packages (unit) | PASS | `test_package` 28+ blocks on six families | `028e693` |
| Extensions | PASS | `test_plugin`, external extension builds | `028e693` |
| External corpus | 14 equivalent of 16 Xmake-buildable | 14 original + 28 probed; see `external-projects.md` | `893eeff` |
| Object cache | PASS | `test_objcache`; portable-key adversarial audit PARTIAL | `028e693` |
| Distribution candidates | PASS | 349-file TermLib archive (604 tests inside), 61-module rock, 69-file luamake archive; see `distribution.md` | `8c378ba` |
| Termux (real device) | BLOCKED | no Lua interpreter; package lock from another session (not killed) | - |
| ARM64/Bionic CI | NOT EXECUTED | workflow prepared; QEMU prohibited on this host | - |

## Applications

| Application | Tests | Independent run | Captures |
| --- | --- | --- | --- |
| DB Explorer | `test_dbexplorer` (21) + `test_dbexplorer_app` (17) + `stress_dbexplorer` (24 checks at 100k, 18 at 1M) | yes (PTY, installed TermLib) | `docs/captures/dbexplorer.*` |
| Log Viewer | `test_logviewer` (15) + `test_logviewer_app` (14) | yes (PTY, installed TermLib) | `docs/captures/logviewer.*` |

## Benchmarks

Recorded in `benchmarks.md`: DB Explorer at 1k/100k/1M rows, Log Viewer at
1M/5M lines, the G7 object-cache comparison, and the historical G7/Xmake
numbers. Not re-run this session: the G7-vs-G8 TermLib micro-benchmarks and
the luamake-vs-Xmake competitive suite (their harnesses exist).

## Not covered (honest gaps)

- Remote object cache (P2, design only).
- Real kitty/foot terminal runs (no display) and screen-reader compatibility.
- Studio document-level extensions and full symbol navigation.
- Notes keyboard matrix.
- 30-project external corpus: not reachable with the projects available on
  this host (16 Xmake-buildable).
