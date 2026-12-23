# Official Lua 5.4.9 suite adapted to LuaNC

- Pins: product `dede078`, LuaNC `8c9ed1e`; oracle `lua5.4`; level -O1; mode dynamic
- Suite: `lua-5.4.9-tests` (MIT, fetched, hash-verified, never edited)
- Result: **32 files, 16 pass, 5 skip, 3 known, 7 NEW, 5 XPASS**
- By category: environment=5, excluded=1, pass=16, runtime=4, semantics=6

| Verdict | Status | Category | File | Detail |
| --- | --- | --- | --- | --- |
| PASS | PASS | pass | `api` |  |
| SKIP | SKIP | environment | `attrib` | reference exit 1: lua5.4: ...ermLib/quality/.work/official/lua-5.4.9-tests/attrib.lua:272: assertion failed! stack traceback: 	[C]: in function 'assert' 	...ermLib/quality/.work/ |
| SKIP | SKIP | environment | `big` | reference exit 1: lua5.4: attempt to yield from outside a coroutine stack traceback: 	[C]: in function 'coroutine.yield' 	...b/TermLib/quality/.work/official/lua-5.4.9-tests/big. |
| PASS | PASS | pass | `bitwise` |  |
| PASS | PASS | pass | `bwcoercion` |  |
| NEW | TIMEOUT | runtime | `calls` | native run exceeded 120s |
| XPASS | PASS | pass | `closure` |  |
| PASS | PASS | pass | `code` |  |
| KNOWN | TIMEOUT | runtime | `constructs` | native run exceeded 120s |
| XPASS | PASS | pass | `coroutine` |  |
| NEW | FAIL | semantics | `cstack` | exit 1: .lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/cstack.lua:108: assertion failed! ....................................................................................................................... |
| NEW | FAIL | semantics | `db` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/db.lua:44: assertion failed! |
| NEW | FAIL | semantics | `errors` | exit 1: lua: /home/runner/work/TermLib/TermLib/quality/.work/official/lua-5.4.9-tests/errors.lua:30: assertion failed! |
| SKIP | SKIP | environment | `events` | reference signal 11: Segmentation fault (core dumped) |
| SKIP | SKIP | environment | `files` | reference exit 1: lua5.4: ...TermLib/quality/.work/official/lua-5.4.9-tests/files.lua:84: assertion failed! stack traceback: 	[C]: in function 'assert' 	...TermLib/quality/.work/ |
| KNOWN | TIMEOUT | runtime | `gc` | native run exceeded 120s |
| PASS | PASS | pass | `gengc` |  |
| PASS | PASS | pass | `goto` |  |
| XPASS | PASS | pass | `literals` |  |
| NEW | TIMEOUT | runtime | `locals` | native run exceeded 120s |
| SKIP | SKIP | environment | `main` | reference exit 1: lua5.4: module 'lib2-v2' not found: 	no field package.preload['lib2-v2'] 	no file '/usr/local/share/lua/5.4/lib2-v2.lua' 	no file '/usr/local/share/lua/5.4/lib2 |
| NEW | PASS_STDOUT_DIFF | semantics | `math` | line 6 ref="random seeds: 1798050585, 94415748149272" got="random seeds: 1798050592, 94223478595600" |
| XPASS | PASS | pass | `nextvar` |  |
| PASS | PASS | pass | `pm` |  |
| NEW | PASS_STDOUT_DIFF | semantics | `sort` | line 5 ref="sorting 50000 random elements in 12.27 msec." got="sorting 50000 random elements in 11.62 msec." |
| XPASS | PASS | pass | `strings` |  |
| PASS | PASS | pass | `tpack` |  |
| PASS | PASS | pass | `tracegc` |  |
| PASS | PASS | pass | `utf8` |  |
| PASS | PASS | pass | `vararg` |  |
| KNOWN | FAIL | semantics | `verybig` | exit 1: lua: [string "/tmp/lua_zMteAS"]:166: function or expression needs too many registers |
| EXCLUDED | EXCLUDED | excluded | `heavy` | resource-limit file; run on demand with --files=heavy |
