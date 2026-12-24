# Official Lua 5.4.9 suite adapted to LuaNC

- Pins: product `eb797c0`, LuaNC `eb797c0`; oracle `lua5.4`; level -O1; mode strict
- Suite: `lua-5.4.9-tests` (MIT, fetched, hash-verified, never edited)
- Result: **3 files, 2 pass, 0 skip, 1 known, 0 NEW, 1 XPASS**
- By category: pass=2, semantics=1

| Verdict | Status | Category | File | Detail |
| --- | --- | --- | --- | --- |
| XPASS | PASS | pass | `coroutine` |  |
| PASS | PASS | pass | `closure` |  |
| KNOWN | FAIL | semantics | `errors` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:46: assertion failed! |
