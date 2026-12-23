# Official Lua 5.4.9 matrix

- Product `dede078`, LuaNC `44af33c`, level -O1
- Suite `lua-5.4.9-tests` (MIT, hash-verified, never edited); oracle: PUC Lua 5.4
- Modes: strict, dynamic
  - `strict`: **32 files: 7 pass, 5 skip, 13 known, 6 NEW, 1 XPASS**
  - `dynamic`: **32 files: 11 pass, 5 skip, 5 known, 10 NEW, 1 XPASS**

## Fully passed in every mode (7)

| File | strict | dynamic |
| --- | --- | --- |
| `api` | PASS | PASS |
| `bwcoercion` | PASS | PASS |
| `code` | PASS | PASS |
| `gengc` | PASS | PASS |
| `tpack` | PASS (XPASS) | PASS (XPASS) |
| `tracegc` | PASS | PASS |
| `vararg` | PASS | PASS |

## Passes only with Native Dynamic (strict AOT contract incompatible) (4)

The AOT contract rejects these files; Native Dynamic runs them. Not a strict pass.

| File | strict | dynamic |
| --- | --- | --- |
| `bitwise` | COMPILE_ERROR (KNOWN) | PASS |
| `goto` | FAIL (KNOWN) | PASS |
| `pm` | FAIL (KNOWN) | PASS |
| `utf8` | FAIL (KNOWN) | PASS |

## Passes in strict AOT but fails in Native Dynamic (0)

A dynamic-mode regression: the chunk loader path fails where ahead-of-time code works.


## Fails in every mode (11)

| File | strict | dynamic |
| --- | --- | --- |
| `constructs` | FAIL (KNOWN) | FAIL (NEW) |
| `coroutine` | FAIL (KNOWN) | FAIL (KNOWN) |
| `cstack` | FAIL (NEW) | FAIL (NEW) |
| `db` | FAIL (NEW) | FAIL (NEW) |
| `errors` | FAIL (NEW) | FAIL (NEW) |
| `literals` | FAIL (KNOWN) | FAIL (KNOWN) |
| `math` | FAIL (KNOWN) | FAIL (NEW) |
| `nextvar` | FAIL (NEW) | FAIL (NEW) |
| `sort` | FAIL (NEW) | FAIL (NEW) |
| `strings` | FAIL (KNOWN) | FAIL (NEW) |
| `verybig` | FAIL (KNOWN) | FAIL (KNOWN) |

## Timeout (4)

| File | strict | dynamic |
| --- | --- | --- |
| `calls` | FAIL (KNOWN) | TIMEOUT (NEW) |
| `closure` | TIMEOUT (KNOWN) | TIMEOUT (KNOWN) |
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

## Excluded on purpose (1)

| File | strict | dynamic |
| --- | --- | --- |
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
| `events` | SKIP | SKIP | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/events.lua:392: assertion failed! stack traceback: 	[C]: in function 'assert' 	...erm |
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
| `bwcoercion` | PASS | PASS |  |
| `code` | PASS | PASS |  |
| `gengc` | PASS | PASS |  |
| `tpack` | XPASS | PASS |  |
| `tracegc` | PASS | PASS |  |
| `vararg` | PASS | PASS |  |

## runtime (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `closure` | KNOWN | TIMEOUT | native run exceeded 120s |

## semantics (8)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `coroutine` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:238: attempt to index a nil value (local 'f') |
| `cstack` | NEW | FAIL | exit 1: .lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/cstack.lua:108: assertion failed! ....................................... |
| `db` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/db.lua:33: assertion failed! |
| `errors` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:21: assertion failed! |
| `goto` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/goto.lua:8: assertion failed! |
| `literals` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:9: |
| `nextvar` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/nextvar.lua:488: assertion failed! |
| `sort` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:98: assertion failed! |

## stdlib-missing (4)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `calls` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/calls.lua:80: attempt to call a nil value (global 'load') |
| `gc` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/gc.lua:122: attempt to call a nil value (global 'load') |
| `pm` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/pm.lua:211: attempt to call a nil value (global 'load') |
| `strings` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:201: attempt to call a nil value (global 'load') |

## stdlib-module (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `bitwise` | KNOWN | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: ...ermLib/quality/.work/official/lua-5.4.9-tests/bitwise.lua:210:22: semantic: module 'bit32' not found |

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

## pass (11)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `api` | PASS | PASS |  |
| `bitwise` | PASS | PASS |  |
| `bwcoercion` | PASS | PASS |  |
| `code` | PASS | PASS |  |
| `gengc` | PASS | PASS |  |
| `goto` | PASS | PASS |  |
| `pm` | PASS | PASS |  |
| `tpack` | XPASS | PASS |  |
| `tracegc` | PASS | PASS |  |
| `utf8` | PASS | PASS |  |
| `vararg` | PASS | PASS |  |

## runtime (4)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `calls` | NEW | TIMEOUT | native run exceeded 120s |
| `closure` | KNOWN | TIMEOUT | native run exceeded 120s |
| `gc` | KNOWN | TIMEOUT | native run exceeded 120s |
| `locals` | NEW | TIMEOUT | native run exceeded 120s |

## semantics (11)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `constructs` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/constructs.lua:10: assertion failed! |
| `coroutine` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:238: attempt to index a nil value (local 'f') |
| `cstack` | NEW | FAIL | exit 1: .lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/cstack.lua:108: assertion failed! ....................................... |
| `db` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/db.lua:33: assertion failed! |
| `errors` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:40: assertion failed! |
| `literals` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:83: assertion failed! |
| `math` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/math.lua:418: assertion failed! |
| `nextvar` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/nextvar.lua:488: assertion failed! |
| `sort` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:98: assertion failed! |
| `strings` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:407: invalid value (at index -9223372036854775808) in table fo |
| `verybig` | KNOWN | FAIL | exit 1: lua: luanc: [string "[string "/tmp/lua_QhP87n"]"]:166:9: semantic: function or expression needs too many registers |
