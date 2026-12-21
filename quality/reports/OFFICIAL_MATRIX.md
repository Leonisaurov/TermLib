# Official Lua 5.4.9 matrix

- Product `e21215f`, LuaNC `e0860e2`, level -O1
- Suite `lua-5.4.9-tests` (MIT, hash-verified, never edited); oracle: PUC Lua 5.4
- **21 files: 2 pass, 3 skip, 6 known, 10 NEW, 0 XPASS**

## environment (3)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `attrib` | SKIP | SKIP | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/attrib.lua:272: assertion failed! stack traceback: 	[C]: in function 'assert' 	...erm |
| `events` | SKIP | SKIP | reference signal 11: Segmentation fault (core dumped) |
| `files` | SKIP | SKIP | reference exit 1: lua5.4: ...TermLib/quality/.work/official/lua-5.4.9-tests/files.lua:84: assertion failed! stack traceback: 	[C]: in function 'assert' 	...Term |

## pass (2)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `bwcoercion` | PASS | PASS |  |
| `vararg` | PASS | PASS |  |

## runtime (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `closure` | NEW | TIMEOUT | native run exceeded 120s |

## semantics (13)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `calls` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/calls.lua:21: assertion failed! |
| `constructs` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/constructs.lua:75: dynamic code loading is not available in strict AOT mod |
| `coroutine` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:50: assertion failed! |
| `errors` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:20: assertion failed! |
| `gc` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/gc.lua:31: bad argument #1 to 'collectgarbage' (invalid option 'setpause') |
| `goto` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/goto.lua:8: assertion failed! |
| `literals` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:9: |
| `math` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/math.lua:288: dynamic code loading is not available in strict AOT mode |
| `nextvar` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/nextvar.lua:72: assertion failed! |
| `pm` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/pm.lua:184: assertion failed! |
| `sort` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:16: assertion failed! |
| `strings` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:15: assertion failed! |
| `utf8` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/utf8.lua:129: invalid UTF-8 code |

## stdlib-missing (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `locals` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/locals.lua:74: attempt to call a nil value |

## stdlib-module (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `bitwise` | KNOWN | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/bitwise.lua:210:22: semantic: module 'bit32' not |
