# Official Lua 5.4.9 matrix

- Product `2c4f2f8`, LuaNC `ab920b2`, level -O1
- Suite `lua-5.4.9-tests` (MIT, hash-verified, never edited); oracle: PUC Lua 5.4
- Modes: strict, dynamic
  - `strict`: **32 files: 9 pass, 5 skip, 11 known, 5 NEW, 0 XPASS**
  - `dynamic`: **32 files: 15 pass, 5 skip, 3 known, 7 NEW, 2 XPASS**

## Fully passed in every mode (9)

| File | strict | dynamic |
| --- | --- | --- |
| `api` | PASS | PASS |
| `bwcoercion` | PASS | PASS |
| `closure` | PASS | PASS |
| `code` | PASS | PASS |
| `gengc` | PASS | PASS |
| `nextvar` | PASS | PASS |
| `tpack` | PASS | PASS |
| `tracegc` | PASS | PASS |
| `vararg` | PASS | PASS |

## Passes only with Native Dynamic (strict mode does not pass them) (6)

Native Dynamic runs these files and strict does not (the AOT contract rejects a run-time chunk, or a module is missing); not a strict pass.

| File | strict | dynamic |
| --- | --- | --- |
| `bitwise` | COMPILE_ERROR (KNOWN) | PASS |
| `goto` | FAIL (KNOWN) | PASS |
| `literals` | FAIL (KNOWN) | PASS (XPASS) |
| `pm` | FAIL (KNOWN) | PASS |
| `strings` | FAIL (KNOWN) | PASS (XPASS) |
| `utf8` | FAIL (KNOWN) | PASS |

## Passes in strict AOT but fails in Native Dynamic (0)

A dynamic-mode regression: the chunk loader path fails where ahead-of-time code works.


## Fails in every mode (6)

| File | strict | dynamic |
| --- | --- | --- |
| `coroutine` | FAIL (NEW) | FAIL (NEW) |
| `db` | FAIL (NEW) | FAIL (NEW) |
| `errors` | FAIL (NEW) | FAIL (NEW) |
| `math` | FAIL (KNOWN) | PASS_STDOUT_DIFF (NEW) |
| `sort` | FAIL (NEW) | PASS_STDOUT_DIFF (NEW) |
| `verybig` | FAIL (KNOWN) | FAIL (KNOWN) |

## Timeout (4)

| File | strict | dynamic |
| --- | --- | --- |
| `calls` | FAIL (KNOWN) | TIMEOUT (NEW) |
| `constructs` | FAIL (KNOWN) | TIMEOUT (KNOWN) |
| `gc` | FAIL (KNOWN) | TIMEOUT (KNOWN) |
| `locals` | FAIL (NEW) | TIMEOUT (NEW) |

## SKIP: the oracle itself cannot run the file here (environment) (5)

| File | strict | dynamic |
| --- | --- | --- |
| `attrib` | SKIP | SKIP |
| `big` | SKIP | SKIP |
| `events` | SKIP | SKIP |
| `files` | SKIP | SKIP |
| `main` | SKIP | SKIP |

## Excluded on purpose (2)

| File | strict | dynamic |
| --- | --- | --- |
| `cstack` | EXCLUDED | EXCLUDED |
| `heavy` | EXCLUDED | EXCLUDED |

# Detail: strict mode

## aot-contract (5)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `constructs` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/constructs.lua:75: dynamic code loading is not available in strict AOT mod |
| `locals` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/locals.lua:95: dynamic code loading is not available in strict AOT mode |
| `math` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/math.lua:288: dynamic code loading is not available in strict AOT mode |
| `utf8` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/utf8.lua:32: dynamic code loading is not available in strict AOT mode |
| `verybig` | KNOWN | FAIL | exit 1: lua: dynamic code loading is not available in strict AOT mode |

## environment (5)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `attrib` | SKIP | SKIP | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/attrib.lua:272: assertion failed! stack traceback: 	[C]: in function 'assert' 	...erm |
| `big` | SKIP | SKIP | reference exit 1: lua5.4: attempt to yield from outside a coroutine stack traceback: 	[C]: in function 'coroutine.yield' 	...b/TermLib/quality/.work/official/lu |
| `events` | SKIP | SKIP | reference signal 11: Segmentation fault (core dumped) |
| `files` | SKIP | SKIP | reference exit 1: lua5.4: ...TermLib/quality/.work/official/lua-5.4.9-tests/files.lua:84: assertion failed! stack traceback: 	[C]: in function 'assert' 	...Term |
| `main` | SKIP | SKIP | reference exit 1: lua5.4: module 'lib2-v2' not found: 	no field package.preload['lib2-v2'] 	no file '/usr/local/share/lua/5.4/lib2-v2.lua' 	no file '/usr/local/ |

## excluded (2)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `cstack` | EXCLUDED | EXCLUDED | resource-limit file; run on demand with --files=cstack |
| `heavy` | EXCLUDED | EXCLUDED | resource-limit file; run on demand with --files=heavy |

## pass (9)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `api` | PASS | PASS |  |
| `bwcoercion` | PASS | PASS |  |
| `closure` | PASS | PASS |  |
| `code` | PASS | PASS |  |
| `gengc` | PASS | PASS |  |
| `nextvar` | PASS | PASS |  |
| `tpack` | PASS | PASS |  |
| `tracegc` | PASS | PASS |  |
| `vararg` | PASS | PASS |  |

## semantics (5)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `coroutine` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:307: attempt to index a nil value (local 'v') |
| `db` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/db.lua:44: assertion failed! |
| `errors` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:46: assertion failed! |
| `goto` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/goto.lua:8: assertion failed! |
| `literals` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:9: |

## stdlib-missing (5)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `calls` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/calls.lua:80: attempt to call a nil value (global 'load') |
| `gc` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/gc.lua:122: attempt to call a nil value (global 'load') |
| `pm` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/pm.lua:211: attempt to call a nil value (global 'load') |
| `sort` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:297: attempt to call a nil value (global 'load') |
| `strings` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:201: attempt to call a nil value (global 'load') |

## stdlib-module (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `bitwise` | KNOWN | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: ...rmLib/quality/.work/official/lua-5.4.9-tests/bitwise.lua:210:22: semantic: module 'bit32' not found |

# Detail: dynamic mode

## environment (5)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `attrib` | SKIP | SKIP | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/attrib.lua:272: assertion failed! stack traceback: 	[C]: in function 'assert' 	...erm |
| `big` | SKIP | SKIP | reference exit 1: lua5.4: attempt to yield from outside a coroutine stack traceback: 	[C]: in function 'coroutine.yield' 	...b/TermLib/quality/.work/official/lu |
| `events` | SKIP | SKIP | reference signal 11: Segmentation fault (core dumped) |
| `files` | SKIP | SKIP | reference exit 1: lua5.4: ...TermLib/quality/.work/official/lua-5.4.9-tests/files.lua:84: assertion failed! stack traceback: 	[C]: in function 'assert' 	...Term |
| `main` | SKIP | SKIP | reference exit 1: lua5.4: module 'lib2-v2' not found: 	no field package.preload['lib2-v2'] 	no file '/usr/local/share/lua/5.4/lib2-v2.lua' 	no file '/usr/local/ |

## excluded (2)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `cstack` | EXCLUDED | EXCLUDED | resource-limit file; run on demand with --files=cstack |
| `heavy` | EXCLUDED | EXCLUDED | resource-limit file; run on demand with --files=heavy |

## pass (15)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `api` | PASS | PASS |  |
| `bitwise` | PASS | PASS |  |
| `bwcoercion` | PASS | PASS |  |
| `closure` | PASS | PASS |  |
| `code` | PASS | PASS |  |
| `gengc` | PASS | PASS |  |
| `goto` | PASS | PASS |  |
| `literals` | XPASS | PASS |  |
| `nextvar` | PASS | PASS |  |
| `pm` | PASS | PASS |  |
| `strings` | XPASS | PASS |  |
| `tpack` | PASS | PASS |  |
| `tracegc` | PASS | PASS |  |
| `utf8` | PASS | PASS |  |
| `vararg` | PASS | PASS |  |

## runtime (4)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `calls` | NEW | TIMEOUT | native run exceeded 120s |
| `constructs` | KNOWN | TIMEOUT | native run exceeded 120s |
| `gc` | KNOWN | TIMEOUT | native run exceeded 120s |
| `locals` | NEW | TIMEOUT | native run exceeded 120s |

## semantics (6)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `coroutine` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:307: attempt to index a nil value (local 'v') |
| `db` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/db.lua:44: assertion failed! |
| `errors` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:30: assertion failed! |
| `math` | NEW | PASS_STDOUT_DIFF | line 6 ref="random seeds: 1798064118, 93890234576920" got="random seeds: 1798064124, 94863898353680" |
| `sort` | NEW | PASS_STDOUT_DIFF | line 5 ref="sorting 50000 random elements in 12.24 msec." got="sorting 50000 random elements in 11.55 msec." |
| `verybig` | KNOWN | FAIL | exit 1: lua: [string "/tmp/lua_ytC5fm"]:166: function or expression needs too many registers |
