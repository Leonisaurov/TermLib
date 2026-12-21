# Official Lua 5.4.9 suite adapted to LuaNC

- Pins: TermLib `2f56c16`, LuaNC `34a754e`; oracle `lua5.4`; level -O1
- Suite: `lua-5.4.9-tests` (MIT, fetched, hash-verified, never edited)
- Result: **13 files, 1 pass, 0 skip, 12 failed**

| Status | File | Detail |
| --- | --- | --- |
| COMPILE_ERROR | `constructs` | compile exit 1 stdout: stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/constructs.lua:6:23: semantic: module 'debug' not found |
| COMPILE_ERROR | `errors` | compile exit 1 stdout: stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/errors.lua:6:22: semantic: module 'debug' not found |
| COMPILE_ERROR | `events` | compile exit 1 stdout: stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/events.lua:6:22: semantic: module 'debug' not found |
| COMPILE_ERROR | `goto` | compile exit 1 stdout: stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/goto.lua:157:23: semantic: module 'debug' not found |
| COMPILE_ERROR | `literals` | compile exit 1 stdout: stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/literals.lua:6:23: semantic: module 'debug' not found |
| COMPILE_ERROR | `locals` | compile exit 1 stdout: stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/locals.lua:227:5: semantic: to-be-closed variable must have a value |
| FAIL | `math` | exit 1: lua: /home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/math.lua:9: attempt to call a nil value |
| COMPILE_ERROR | `nextvar` | compile exit 1 stdout: stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/nextvar.lua:543:24: semantic: module 'debug' not found |
| FAIL | `pm` | exit 1: lua: /home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/pm.lua:184: assertion failed! |
| FAIL | `sort` | exit 1: lua: /home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/sort.lua:16: assertion failed! |
| FAIL | `strings` | exit 1: lua: /home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/strings.lua:112: attempt to call a nil value |
| FAIL | `utf8` | exit 1: lua: /home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/official/lua-5.4.9-tests/utf8.lua:8: loop or previous error loading module 'utf8' |
| PASS | `vararg` |  |
