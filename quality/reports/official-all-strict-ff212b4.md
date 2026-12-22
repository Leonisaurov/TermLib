# Official Lua 5.4.9 suite adapted to LuaNC

- Pins: product `53d9671`, LuaNC `ff212b4`; oracle `lua5.4`; level -O1; mode strict
- Suite: `lua-5.4.9-tests` (MIT, fetched, hash-verified, never edited)
- Result: **32 files, 6 pass, 5 skip, 19 known, 1 NEW, 0 XPASS**
- By category: aot-contract=3, environment=5, excluded=1, pass=6, runtime=2, semantics=8, stdlib-missing=6, stdlib-module=1

| Verdict | Status | Category | File | Detail |
| --- | --- | --- | --- | --- |
| PASS | PASS | pass | `api` |  |
| SKIP | SKIP | environment | `attrib` | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/attrib.lua:272: assertion failed! stack traceback: 	[C]: in function 'assert' 	...ermLib/quality/.work/ |
| SKIP | SKIP | environment | `big` | reference exit 1: lua5.4: attempt to yield from outside a coroutine stack traceback: 	[C]: in function 'coroutine.yield' 	...b/TermLib/quality/.work/official/lua-5.4.9-tests/big. |
| KNOWN | COMPILE_ERROR | stdlib-module | `bitwise` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/bitwise.lua:210:22: semantic: module 'bit32' not found |
| PASS | PASS | pass | `bwcoercion` |  |
| KNOWN | FAIL | stdlib-missing | `calls` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/calls.lua:80: attempt to call a nil value |
| KNOWN | TIMEOUT | runtime | `closure` | native run exceeded 120s |
| PASS | PASS | pass | `code` |  |
| KNOWN | FAIL | aot-contract | `constructs` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/constructs.lua:75: dynamic code loading is not available in strict AOT mode |
| KNOWN | FAIL | semantics | `coroutine` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:238: attempt to index a nil value |
| KNOWN | FAIL | semantics | `cstack` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/cstack.lua:24: stack overflow |
| KNOWN | FAIL | stdlib-missing | `db` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/db.lua:16: attempt to call a nil value |
| KNOWN | FAIL | semantics | `errors` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:20: assertion failed! |
| SKIP | SKIP | environment | `events` | reference signal 11: Segmentation fault (core dumped) |
| SKIP | SKIP | environment | `files` | reference exit 1: lua5.4: ...TermLib/quality/.work/official/lua-5.4.9-tests/files.lua:84: assertion failed! stack traceback: 	[C]: in function 'assert' 	...TermLib/quality/.work/ |
| KNOWN | FAIL | stdlib-missing | `gc` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/gc.lua:122: attempt to call a nil value |
| PASS | PASS | pass | `gengc` |  |
| KNOWN | FAIL | semantics | `goto` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/goto.lua:8: assertion failed! |
| KNOWN | FAIL | semantics | `literals` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:9: |
| KNOWN | FAIL | stdlib-missing | `locals` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/locals.lua:74: attempt to call a nil value |
| SKIP | SKIP | environment | `main` | reference exit 1: lua5.4: module 'lib2-v2' not found: 	no field package.preload['lib2-v2'] 	no file '/usr/local/share/lua/5.4/lib2-v2.lua' 	no file '/usr/local/share/lua/5.4/lib2 |
| KNOWN | FAIL | aot-contract | `math` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/math.lua:288: dynamic code loading is not available in strict AOT mode |
| KNOWN | FAIL | semantics | `nextvar` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/nextvar.lua:8: assertion failed! |
| KNOWN | FAIL | stdlib-missing | `pm` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/pm.lua:211: attempt to call a nil value |
| KNOWN | FAIL | semantics | `sort` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:16: assertion failed! |
| KNOWN | FAIL | stdlib-missing | `strings` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:201: attempt to call a nil value |
| KNOWN | FAIL | semantics | `tpack` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/tpack.lua:41: assertion failed! |
| PASS | PASS | pass | `tracegc` |  |
| NEW | CRASH | runtime | `utf8` | signal 6: *** stack smashing detected ***: terminated Aborted (core dumped)  |
| PASS | PASS | pass | `vararg` |  |
| KNOWN | FAIL | aot-contract | `verybig` | exit 1: lua: dynamic code loading is not available in strict AOT mode |
| EXCLUDED | EXCLUDED | excluded | `heavy` | resource-limit file; run on demand with --files=heavy |
