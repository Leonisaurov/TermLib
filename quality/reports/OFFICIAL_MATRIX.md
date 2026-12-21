# Official Lua 5.4.9 matrix

- Product `a5aec18`, LuaNC `b88f697`, level -O1
- Suite `lua-5.4.9-tests` (MIT, hash-verified, never edited); oracle: PUC Lua 5.4
- **32 files: 6 pass, 5 skip, 16 known, 4 NEW, 0 XPASS**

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

## runtime (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `closure` | KNOWN | TIMEOUT | native run exceeded 120s |

## semantics (16)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `calls` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/calls.lua:21: assertion failed! |
| `constructs` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/constructs.lua:75: dynamic code loading is not available in strict AOT mod |
| `coroutine` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:50: assertion failed! |
| `cstack` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/cstack.lua:24: stack overflow |
| `errors` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:20: assertion failed! |
| `gc` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/gc.lua:31: bad argument #1 to 'collectgarbage' (invalid option 'setpause') |
| `goto` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/goto.lua:8: assertion failed! |
| `literals` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:9: |
| `math` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/math.lua:288: dynamic code loading is not available in strict AOT mode |
| `nextvar` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/nextvar.lua:72: assertion failed! |
| `pm` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/pm.lua:184: assertion failed! |
| `sort` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:16: assertion failed! |
| `strings` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:15: assertion failed! |
| `tpack` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/tpack.lua:41: assertion failed! |
| `utf8` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/utf8.lua:129: invalid UTF-8 code |
| `verybig` | NEW | FAIL | exit 1: lua: dynamic code loading is not available in strict AOT mode |

## stdlib-missing (2)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `db` | NEW | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/db.lua:16: attempt to call a nil value |
| `locals` | KNOWN | FAIL | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/locals.lua:74: attempt to call a nil value |

## stdlib-module (1)

| File | Verdict | Status | Detail |
| --- | --- | --- | --- |
| `bitwise` | KNOWN | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/bitwise.lua:210:22: semantic: module 'bit32' not |
