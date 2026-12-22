# Official Lua 5.4.9 matrix

- Product `53d9671`, LuaNC `ff212b4`, level -O1
- Suite `lua-5.4.9-tests` (MIT, hash-verified, never edited); oracle: PUC Lua 5.4
- Modes: strict, dynamic
  - `strict`: **32 files: 6 pass, 5 skip, 19 known, 1 NEW, 0 XPASS**
  - `dynamic`: **32 files: 7 pass, 5 skip, 18 known, 1 NEW, 0 XPASS**

## Fully passed in every mode (6)

| File | strict | dynamic |
| --- | --- | --- |
| `api` | PASS | PASS |
| `bwcoercion` | PASS | PASS |
| `code` | PASS | PASS |
| `gengc` | PASS | PASS |
| `tracegc` | PASS | PASS |
| `vararg` | PASS | PASS |

## Passes only with Native Dynamic (strict AOT contract incompatible) (1)

The AOT contract rejects these files; Native Dynamic runs them. Not a strict pass.

| File | strict | dynamic |
| --- | --- | --- |
| `bitwise` | COMPILE_ERROR (KNOWN) | PASS |

## Passes in strict AOT but fails in Native Dynamic (0)

A dynamic-mode regression: the chunk loader path fails where ahead-of-time code works.


## Fails in every mode (16)

| File | strict | dynamic |
| --- | --- | --- |
| `calls` | FAIL (KNOWN) | FAIL (KNOWN) |
| `coroutine` | FAIL (KNOWN) | FAIL (KNOWN) |
| `cstack` | FAIL (KNOWN) | FAIL (KNOWN) |
| `db` | FAIL (KNOWN) | FAIL (KNOWN) |
| `errors` | FAIL (KNOWN) | FAIL (KNOWN) |
| `goto` | FAIL (KNOWN) | FAIL (KNOWN) |
| `literals` | FAIL (KNOWN) | FAIL (KNOWN) |
| `locals` | FAIL (KNOWN) | FAIL (KNOWN) |
| `math` | FAIL (KNOWN) | FAIL (KNOWN) |
| `nextvar` | FAIL (KNOWN) | FAIL (KNOWN) |
| `pm` | FAIL (KNOWN) | FAIL (KNOWN) |
| `sort` | FAIL (KNOWN) | FAIL (KNOWN) |
| `strings` | FAIL (KNOWN) | FAIL (KNOWN) |
| `tpack` | FAIL (KNOWN) | FAIL (KNOWN) |
| `utf8` | CRASH (NEW) | CRASH (NEW) |
| `verybig` | FAIL (KNOWN) | FAIL (KNOWN) |

## Timeout (3)

| File | strict | dynamic |
| --- | --- | --- |
| `closure` | TIMEOUT (KNOWN) | TIMEOUT (KNOWN) |
| `constructs` | FAIL (KNOWN) | TIMEOUT (KNOWN) |
| `gc` | FAIL (KNOWN) | TIMEOUT (KNOWN) |

## SKIP: the oracle itself cannot run the file here (environment) (5)

| File | strict | dynamic |
| --- | --- | --- |
| `attrib` | SKIP | SKIP |
| `big` | SKIP | SKIP |
| `events` | SKIP | SKIP |
| `files` | SKIP | SKIP |
| `main` | SKIP | SKIP |

## Excluded on purpose (1)

| File | strict | dynamic |
| --- | --- | --- |
| `heavy` | EXCLUDED | EXCLUDED |

# Detail: strict mode

## aot-contract (3)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `constructs` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/constructs.lua:75: dynamic code loading is not available in strict AOT mod |
| `math` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/math.lua:288: dynamic code loading is not available in strict AOT mode |
| `verybig` | KNOWN | FAIL | exit 1: lua: dynamic code loading is not available in strict AOT mode |

## environment (5)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `attrib` | SKIP | SKIP | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/attrib.lua:272: assertion failed! stack traceback: 	[C]: in function 'assert' 	...erm |
| `big` | SKIP | SKIP | reference exit 1: lua5.4: attempt to yield from outside a coroutine stack traceback: 	[C]: in function 'coroutine.yield' 	...b/TermLib/quality/.work/official/lu |
| `events` | SKIP | SKIP | reference signal 11: Segmentation fault (core dumped) |
| `files` | SKIP | SKIP | reference exit 1: lua5.4: ...TermLib/quality/.work/official/lua-5.4.9-tests/files.lua:84: assertion failed! stack traceback: 	[C]: in function 'assert' 	...Term |
| `main` | SKIP | SKIP | reference exit 1: lua5.4: module 'lib2-v2' not found: 	no field package.preload['lib2-v2'] 	no file '/usr/local/share/lua/5.4/lib2-v2.lua' 	no file '/usr/local/ |

## excluded (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `heavy` | EXCLUDED | EXCLUDED | resource-limit file; run on demand with --files=heavy |

## pass (6)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `api` | PASS | PASS |  |
| `bwcoercion` | PASS | PASS |  |
| `code` | PASS | PASS |  |
| `gengc` | PASS | PASS |  |
| `tracegc` | PASS | PASS |  |
| `vararg` | PASS | PASS |  |

## runtime (2)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `closure` | KNOWN | TIMEOUT | native run exceeded 120s |
| `utf8` | NEW | CRASH | signal 6: *** stack smashing detected ***: terminated Aborted (core dumped)  |

## semantics (8)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `coroutine` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:238: attempt to index a nil value |
| `cstack` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/cstack.lua:24: stack overflow |
| `errors` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:20: assertion failed! |
| `goto` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/goto.lua:8: assertion failed! |
| `literals` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:9: |
| `nextvar` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/nextvar.lua:8: assertion failed! |
| `sort` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:16: assertion failed! |
| `tpack` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/tpack.lua:41: assertion failed! |

## stdlib-missing (6)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `calls` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/calls.lua:80: attempt to call a nil value |
| `db` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/db.lua:16: attempt to call a nil value |
| `gc` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/gc.lua:122: attempt to call a nil value |
| `locals` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/locals.lua:74: attempt to call a nil value |
| `pm` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/pm.lua:211: attempt to call a nil value |
| `strings` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:201: attempt to call a nil value |

## stdlib-module (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `bitwise` | KNOWN | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/bitwise.lua:210:22: semantic: module 'bit32' not |

# Detail: dynamic mode

## environment (5)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `attrib` | SKIP | SKIP | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/attrib.lua:272: assertion failed! stack traceback: 	[C]: in function 'assert' 	...erm |
| `big` | SKIP | SKIP | reference exit 1: lua5.4: attempt to yield from outside a coroutine stack traceback: 	[C]: in function 'coroutine.yield' 	...b/TermLib/quality/.work/official/lu |
| `events` | SKIP | SKIP | reference signal 11: Segmentation fault (core dumped) |
| `files` | SKIP | SKIP | reference exit 1: lua5.4: ...TermLib/quality/.work/official/lua-5.4.9-tests/files.lua:84: assertion failed! stack traceback: 	[C]: in function 'assert' 	...Term |
| `main` | SKIP | SKIP | reference exit 1: lua5.4: module 'lib2-v2' not found: 	no field package.preload['lib2-v2'] 	no file '/usr/local/share/lua/5.4/lib2-v2.lua' 	no file '/usr/local/ |

## excluded (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `heavy` | EXCLUDED | EXCLUDED | resource-limit file; run on demand with --files=heavy |

## pass (7)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `api` | PASS | PASS |  |
| `bitwise` | PASS | PASS |  |
| `bwcoercion` | PASS | PASS |  |
| `code` | PASS | PASS |  |
| `gengc` | PASS | PASS |  |
| `tracegc` | PASS | PASS |  |
| `vararg` | PASS | PASS |  |

## runtime (4)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `closure` | KNOWN | TIMEOUT | native run exceeded 120s |
| `constructs` | KNOWN | TIMEOUT | native run exceeded 120s |
| `gc` | KNOWN | TIMEOUT | native run exceeded 120s |
| `utf8` | NEW | CRASH | signal 6: *** stack smashing detected ***: terminated Aborted (core dumped)  |

## semantics (13)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `calls` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/calls.lua:162: /home/runner/work/TermLib/TermLib/quality/.work/official/lu |
| `coroutine` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:238: attempt to index a nil value |
| `cstack` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/cstack.lua:24: stack overflow |
| `errors` | KNOWN | FAIL | exit 1: lua: [string "tostring()"]:1: assertion failed! |
| `goto` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/goto.lua:8: assertion failed! |
| `literals` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:83: assertion failed! |
| `math` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/math.lua:47: assertion failed! |
| `nextvar` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/nextvar.lua:8: assertion failed! |
| `pm` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/pm.lua:324: assertion failed! |
| `sort` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:16: assertion failed! |
| `strings` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:15: assertion failed! |
| `tpack` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/tpack.lua:41: assertion failed! |
| `verybig` | KNOWN | FAIL | exit 1: lua: luanc: [string "/tmp/lua_hfXBbZ"]:166:8: semantic: function or expression needs too many registers |

## stdlib-missing (2)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `db` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/db.lua:16: attempt to call a nil value |
| `locals` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/locals.lua:74: attempt to call a nil value |
