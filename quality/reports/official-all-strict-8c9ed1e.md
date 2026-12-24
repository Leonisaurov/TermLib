# Official Lua 5.4.9 suite adapted to LuaNC

- Pins: product `dede078`, LuaNC `8c9ed1e`; oracle `lua5.4`; level -O1; mode strict
- Suite: `lua-5.4.9-tests` (MIT, fetched, hash-verified, never edited)
- Result: **32 files, 10 pass, 5 skip, 11 known, 5 NEW, 3 XPASS**
- By category: aot-contract=5, environment=5, excluded=1, pass=10, semantics=5, stdlib-missing=5, stdlib-module=1

| Verdict | Status | Category | File | Detail |
| --- | --- | --- | --- | --- |
| PASS | PASS | pass | `api` |  |
| SKIP | SKIP | environment | `attrib` | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/attrib.lua:272: assertion failed! stack traceback: 	[C]: in function 'assert' 	...ermLib/quality/.work/ |
| SKIP | SKIP | environment | `big` | reference exit 1: lua5.4: attempt to yield from outside a coroutine stack traceback: 	[C]: in function 'coroutine.yield' 	...b/TermLib/quality/.work/official/lua-5.4.9-tests/big. |
| KNOWN | COMPILE_ERROR | stdlib-module | `bitwise` | compile exit 1 stdout: stderr: luanc: ...rmLib/quality/.work/official/lua-5.4.9-tests/bitwise.lua:210:22: semantic: module 'bit32' not found |
| PASS | PASS | pass | `bwcoercion` |  |
| KNOWN | FAIL | stdlib-missing | `calls` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/calls.lua:80: attempt to call a nil value (global 'load') |
| XPASS | PASS | pass | `closure` |  |
| PASS | PASS | pass | `code` |  |
| KNOWN | FAIL | aot-contract | `constructs` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/constructs.lua:75: dynamic code loading is not available in strict AOT mode |
| XPASS | PASS | pass | `coroutine` |  |
| NEW | FAIL | semantics | `cstack` | exit 1: .lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/cstack.lua:108: assertion failed! ....................................................................................................................... |
| NEW | FAIL | semantics | `db` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/db.lua:44: assertion failed! |
| NEW | FAIL | semantics | `errors` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:46: assertion failed! |
| SKIP | SKIP | environment | `events` | reference signal 11: Segmentation fault (core dumped) |
| SKIP | SKIP | environment | `files` | reference exit 1: lua5.4: ...TermLib/quality/.work/official/lua-5.4.9-tests/files.lua:84: assertion failed! stack traceback: 	[C]: in function 'assert' 	...TermLib/quality/.work/ |
| KNOWN | FAIL | stdlib-missing | `gc` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/gc.lua:122: attempt to call a nil value (global 'load') |
| PASS | PASS | pass | `gengc` |  |
| KNOWN | FAIL | semantics | `goto` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/goto.lua:8: assertion failed! |
| KNOWN | FAIL | semantics | `literals` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:9: |
| NEW | FAIL | aot-contract | `locals` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/locals.lua:95: dynamic code loading is not available in strict AOT mode |
| SKIP | SKIP | environment | `main` | reference exit 1: lua5.4: module 'lib2-v2' not found: 	no field package.preload['lib2-v2'] 	no file '/usr/local/share/lua/5.4/lib2-v2.lua' 	no file '/usr/local/share/lua/5.4/lib2 |
| KNOWN | FAIL | aot-contract | `math` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/math.lua:288: dynamic code loading is not available in strict AOT mode |
| XPASS | PASS | pass | `nextvar` |  |
| KNOWN | FAIL | stdlib-missing | `pm` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/pm.lua:211: attempt to call a nil value (global 'load') |
| NEW | FAIL | stdlib-missing | `sort` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:297: attempt to call a nil value (global 'load') |
| KNOWN | FAIL | stdlib-missing | `strings` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:201: attempt to call a nil value (global 'load') |
| PASS | PASS | pass | `tpack` |  |
| PASS | PASS | pass | `tracegc` |  |
| KNOWN | FAIL | aot-contract | `utf8` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/utf8.lua:32: dynamic code loading is not available in strict AOT mode |
| PASS | PASS | pass | `vararg` |  |
| KNOWN | FAIL | aot-contract | `verybig` | exit 1: lua: dynamic code loading is not available in strict AOT mode |
| EXCLUDED | EXCLUDED | excluded | `heavy` | resource-limit file; run on demand with --files=heavy |
