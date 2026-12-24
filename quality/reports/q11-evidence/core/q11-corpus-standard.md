# Differential corpus report

- Reference: `lua5.4`; host: `lua5.4`
- Pins: product `eb797c0`, LuaNC `eb797c0`
- Levels: 0,1,2; GC stress: 50; dynamic: false
- Result: **100 checks, 92 ok, 0 new failures, 8 known failures, 4 fixed**

| Verdict | Status | File | Level | Detail |
| --- | --- | --- | --- | --- |
| KNOWN | STDOUT_DIFF | `12_env_load` | 0 | line 36: ref="  <function>" got="  nil" |
| KNOWN | STDOUT_DIFF | `12_env_load` | 1 | line 36: ref="  <function>" got="  nil" |
| KNOWN | STDOUT_DIFF | `12_env_load` | 2 | line 36: ref="  <function>" got="  nil" |
| KNOWN | STDOUT_DIFF | `12_env_load` | gc50 | line 36: ref="  <function>" got="  nil" |
| KNOWN | STDOUT_DIFF | `23_stdlib_inventory` | 0 | line 9: ref="package.[config=string cpath=string loaded=table loadlib=function path=string preload=table searchers=table searchpath=function]" got="package.[config=string cpath=string loaded=table loadlib=nil path=string preload=table searchers=table searchpath=function]" |
| KNOWN | STDOUT_DIFF | `23_stdlib_inventory` | 1 | line 9: ref="package.[config=string cpath=string loaded=table loadlib=function path=string preload=table searchers=table searchpath=function]" got="package.[config=string cpath=string loaded=table loadlib=nil path=string preload=table searchers=table searchpath=function]" |
| KNOWN | STDOUT_DIFF | `23_stdlib_inventory` | 2 | line 9: ref="package.[config=string cpath=string loaded=table loadlib=function path=string preload=table searchers=table searchpath=function]" got="package.[config=string cpath=string loaded=table loadlib=nil path=string preload=table searchers=table searchpath=function]" |
| KNOWN | STDOUT_DIFF | `23_stdlib_inventory` | gc50 | line 9: ref="package.[config=string cpath=string loaded=table loadlib=function path=string preload=table searchers=table searchpath=function]" got="package.[config=string cpath=string loaded=table loadlib=nil path=string preload=table searchers=table searchpath=function]" |

