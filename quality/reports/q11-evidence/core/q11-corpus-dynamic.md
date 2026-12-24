# Differential corpus report

- Reference: `lua5.4`; host: `lua5.4`
- Pins: product `eb797c0`, LuaNC `eb797c0`
- Levels: 1; GC stress: off; dynamic: true
- Result: **8 checks, 7 ok, 0 new failures, 1 known failures, 0 fixed**

| Verdict | Status | File | Level | Detail |
| --- | --- | --- | --- | --- |
| KNOWN | STDOUT_DIFF | `dyn_02_load_error` | dynamic | line 3: ref="pcall\9false\9[string \"error('boom')\"]:1: boom" got="pcall\9false\9/home/runner/work/TermLib/TermLib/quality/corpus/dynamic/dyn_02_load_error.lua:1: boom" |

