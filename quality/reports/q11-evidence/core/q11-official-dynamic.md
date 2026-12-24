# Official Lua 5.4.9 suite adapted to LuaNC

- Pins: product `eb797c0`, LuaNC `eb797c0`; oracle `lua5.4`; level -O1; mode dynamic
- Suite: `lua-5.4.9-tests` (MIT, fetched, hash-verified, never edited)
- Result: **5 files, 3 pass, 0 skip, 2 known, 0 NEW, 1 XPASS**
- By category: pass=3, semantics=1, stdlib-missing=1

| Verdict | Status | Category | File | Detail |
| --- | --- | --- | --- | --- |
| XPASS | PASS | pass | `coroutine` |  |
| KNOWN | FAIL | semantics | `errors` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:46: assertion failed! |
| PASS | PASS | pass | `closure` |  |
| KNOWN | FAIL | stdlib-missing | `gc` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/gc.lua:122: attempt to call a nil value |
| PASS | PASS | pass | `nextvar` |  |
