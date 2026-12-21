# Official Lua 5.4.9 suite adapted to LuaNC

- Pins: product `2f35570`, LuaNC `ec99150`; oracle `lua5.4`; level -O1
- Suite: `lua-5.4.9-tests` (MIT, fetched, hash-verified, never edited)
- Result: **21 files, 2 pass, 3 skip, 16 failed**

| Status | File | Detail |
| --- | --- | --- |
| SKIP | `attrib` | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/attrib.lua:272: assertion failed! stack traceback: 	[C]: in function 'assert' 	...ermLib/quality/.work/ |
| COMPILE_ERROR | `bitwise` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/bitwise.lua:210:22: semantic: module 'bit32' not found |
| PASS | `bwcoercion` |  |
| COMPILE_ERROR | `calls` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/calls.lua:6:23: semantic: module 'debug' not found |
| COMPILE_ERROR | `closure` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/closure.lua:240:22: semantic: module 'debug' not found |
| COMPILE_ERROR | `constructs` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/constructs.lua:6:23: semantic: module 'debug' not found |
| COMPILE_ERROR | `coroutine` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/coroutine.lua:6:22: semantic: module 'debug' not found |
| COMPILE_ERROR | `errors` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:6:22: semantic: module 'debug' not found |
| SKIP | `events` | reference signal 11: Segmentation fault (core dumped) |
| SKIP | `files` | reference exit 1: lua5.4: ...TermLib/quality/.work/official/lua-5.4.9-tests/files.lua:84: assertion failed! stack traceback: 	[C]: in function 'assert' 	...TermLib/quality/.work/ |
| COMPILE_ERROR | `gc` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/gc.lua:6:22: semantic: module 'debug' not found |
| COMPILE_ERROR | `goto` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/goto.lua:157:23: semantic: module 'debug' not found |
| COMPILE_ERROR | `literals` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/literals.lua:6:23: semantic: module 'debug' not found |
| COMPILE_ERROR | `locals` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/locals.lua:227:5: semantic: to-be-closed variable must have a value |
| FAIL | `math` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/math.lua:9: attempt to call a nil value |
| COMPILE_ERROR | `nextvar` | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/nextvar.lua:543:24: semantic: module 'debug' not found |
| FAIL | `pm` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/pm.lua:184: assertion failed! |
| FAIL | `sort` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/sort.lua:16: assertion failed! |
| FAIL | `strings` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/strings.lua:112: attempt to call a nil value |
| FAIL | `utf8` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/utf8.lua:8: loop or previous error loading module 'utf8' |
| PASS | `vararg` |  |
