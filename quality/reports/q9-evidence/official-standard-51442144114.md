# Official Lua 5.4.9 suite adapted to LuaNC

- Pins: product `2c4f2f8`, LuaNC `ab920b2`; oracle `lua5.4`; level -O1; mode strict
- Suite: `lua-5.4.9-tests` (MIT, fetched, hash-verified, never edited)
- Result: **21 files, 4 pass, 3 skip, 10 known, 4 NEW, 0 XPASS**
- By category: aot-contract=4, environment=3, pass=4, semantics=4, stdlib-missing=5, stdlib-module=1

| Verdict | Status | Category | File | Detail |
| --- | --- | --- | --- | --- |
| SKIP | SKIP | environment | `attrib` | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/attrib.lua:272: assertion failed! stack traceback: 	[C]: in function 'assert' 	...ermLib/quality/.work/ |
| KNOWN | COMPILE_ERROR | stdlib-module | `bitwise` | compile exit 1 stdout: stderr: luanc: ...rmLib/quality/.work/official/lua-5.4.9-tests/bitwise.lua:210:22: semantic: module 'bit32' not found |
| PASS | PASS | pass | `bwcoercion` |  |
| KNOWN | FAIL | stdlib-missing | `calls` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/calls.lua:80: attempt to call a nil value (global 'load') |
| PASS | PASS | pass | `closure` |  |
| KNOWN | FAIL | aot-contract | `constructs` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/constructs.lua:75: dynamic code loading is not available in strict AOT mode |
| NEW | FAIL | semantics | `coroutine` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:307: attempt to index a nil value (local 'v') |
| NEW | FAIL | semantics | `errors` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:46: assertion failed! |
| SKIP | SKIP | environment | `events` | reference signal 11: Segmentation fault (core dumped) |
| SKIP | SKIP | environment | `files` | reference exit 1: lua5.4: ...TermLib/quality/.work/official/lua-5.4.9-tests/files.lua:84: assertion failed! stack traceback: 	[C]: in function 'assert' 	...TermLib/quality/.work/ |
| KNOWN | FAIL | stdlib-missing | `gc` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/gc.lua:122: attempt to call a nil value (global 'load') |
| KNOWN | FAIL | semantics | `goto` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/goto.lua:8: assertion failed! |
| KNOWN | FAIL | semantics | `literals` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:9: |
| NEW | FAIL | aot-contract | `locals` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/locals.lua:95: dynamic code loading is not available in strict AOT mode |
| KNOWN | FAIL | aot-contract | `math` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/math.lua:288: dynamic code loading is not available in strict AOT mode |
| PASS | PASS | pass | `nextvar` |  |
| KNOWN | FAIL | stdlib-missing | `pm` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/pm.lua:211: attempt to call a nil value (global 'load') |
| NEW | FAIL | stdlib-missing | `sort` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:297: attempt to call a nil value (global 'load') |
| KNOWN | FAIL | stdlib-missing | `strings` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:201: attempt to call a nil value (global 'load') |
| KNOWN | FAIL | aot-contract | `utf8` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/utf8.lua:32: dynamic code loading is not available in strict AOT mode |
| PASS | PASS | pass | `vararg` |  |
