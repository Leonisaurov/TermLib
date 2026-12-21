# Differential corpus report

- Reference: `lua5.4`; host: `lua5.4`
- Pins: TermLib `2f56c16`, LuaNC `34a754e`
- Levels: 0,1,2; GC stress: 50; dynamic: false
- Result: **100 checks, 44 ok, 0 new failures, 56 known failures, 0 fixed**

| Verdict | Status | File | Level | Detail |
| --- | --- | --- | --- | --- |
| KNOWN | STDOUT_DIFF | `02_strings` | 0 | line 39: ref="b\\\\0c\\\\\\\"d\\\"\"\9\"0x1.8p+0\"\9\"0x8000000000000000\"" got="b\\\\0c\\\\\\\"d\\\"\"\9\"\\\"1.5\\\"\"\9\"\\\"-9223372036854775808\\\"\"" |
| KNOWN | STDOUT_DIFF | `02_strings` | 1 | line 39: ref="b\\\\0c\\\\\\\"d\\\"\"\9\"0x1.8p+0\"\9\"0x8000000000000000\"" got="b\\\\0c\\\\\\\"d\\\"\"\9\"\\\"1.5\\\"\"\9\"\\\"-9223372036854775808\\\"\"" |
| KNOWN | STDOUT_DIFF | `02_strings` | 2 | line 39: ref="b\\\\0c\\\\\\\"d\\\"\"\9\"0x1.8p+0\"\9\"0x8000000000000000\"" got="b\\\\0c\\\\\\\"d\\\"\"\9\"\\\"1.5\\\"\"\9\"\\\"-9223372036854775808\\\"\"" |
| KNOWN | STDOUT_DIFF | `02_strings` | gc50 | line 39: ref="b\\\\0c\\\\\\\"d\\\"\"\9\"0x1.8p+0\"\9\"0x8000000000000000\"" got="b\\\\0c\\\\\\\"d\\\"\"\9\"\\\"1.5\\\"\"\9\"\\\"-9223372036854775808\\\"\"" |
| KNOWN | CRASH | `04_meta` | 0 | signal 6 (reference exit 0) |
| KNOWN | CRASH | `04_meta` | 1 | signal 6 (reference exit 0) |
| KNOWN | CRASH | `04_meta` | 2 | signal 6 (reference exit 0) |
| KNOWN | CRASH | `04_meta` | gc50 | signal 6 (reference exit 0) |
| KNOWN | STDOUT_DIFF | `06_coroutines` | 0 | line 32: ref="  false\9\"wrapped\"" got="  false\9nil" |
| KNOWN | STDOUT_DIFF | `06_coroutines` | 1 | line 32: ref="  false\9\"wrapped\"" got="  false\9nil" |
| KNOWN | STDOUT_DIFF | `06_coroutines` | 2 | line 32: ref="  false\9\"wrapped\"" got="  false\9nil" |
| KNOWN | STDOUT_DIFF | `06_coroutines` | gc50 | line 32: ref="  false\9\"wrapped\"" got="  false\9nil" |
| KNOWN | STDOUT_DIFF | `07_weak_finalizers` | 0 | line 12: ref="  true" got="  false" |
| KNOWN | STDOUT_DIFF | `07_weak_finalizers` | 1 | line 12: ref="  true" got="  false" |
| KNOWN | STDOUT_DIFF | `07_weak_finalizers` | 2 | line 12: ref="  true" got="  false" |
| KNOWN | STDOUT_DIFF | `07_weak_finalizers` | gc50 | line 12: ref="  true" got="  false" |
| KNOWN | STDOUT_DIFF | `08_gc` | 0 | line 4: ref="  true" got="  0" |
| KNOWN | STDOUT_DIFF | `08_gc` | 1 | line 4: ref="  true" got="  0" |
| KNOWN | STDOUT_DIFF | `08_gc` | 2 | line 4: ref="  true" got="  0" |
| KNOWN | STDOUT_DIFF | `08_gc` | gc50 | line 4: ref="  true" got="  0" |
| KNOWN | STDOUT_DIFF | `11_utf8` | 0 | line 30: ref="  ERROR <string>" got="  3" |
| KNOWN | STDOUT_DIFF | `11_utf8` | 1 | line 30: ref="  ERROR <string>" got="  3" |
| KNOWN | STDOUT_DIFF | `11_utf8` | 2 | line 30: ref="  ERROR <string>" got="  3" |
| KNOWN | STDOUT_DIFF | `11_utf8` | gc50 | line 30: ref="  ERROR <string>" got="  3" |
| KNOWN | STDOUT_DIFF | `12_env_load` | 0 | line 36: ref="  <function>" got="  nil" |
| KNOWN | STDOUT_DIFF | `12_env_load` | 1 | line 36: ref="  <function>" got="  nil" |
| KNOWN | STDOUT_DIFF | `12_env_load` | 2 | line 36: ref="  <function>" got="  nil" |
| KNOWN | STDOUT_DIFF | `12_env_load` | gc50 | line 36: ref="  <function>" got="  nil" |
| KNOWN | STDOUT_DIFF | `14_tables` | 0 | line 20: ref="  \"2,3,4,4,5\"" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `14_tables` | 1 | line 20: ref="  \"2,3,4,4,5\"" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `14_tables` | 2 | line 20: ref="  \"2,3,4,4,5\"" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `14_tables` | gc50 | line 20: ref="  \"2,3,4,4,5\"" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `15_math` | 0 | line 20: ref="  0.0\0091.0\0090.0\0090.0\0090.0\0090.0" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `15_math` | 1 | line 20: ref="  0.0\0091.0\0090.0\0090.0\0090.0\0090.0" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `15_math` | 2 | line 20: ref="  0.0\0091.0\0090.0\0090.0\0090.0\0090.0" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `15_math` | gc50 | line 20: ref="  0.0\0091.0\0090.0\0090.0\0090.0\0090.0" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `17_format` | 0 | line 39: ref="  \"42\"\9\"-7\"\9\"0x1.8p+0\"\9\"9223372036854775807\"\9\"0x8000000000000000\"" got="  \"\\\"42\\\"\"\9\"\\\"-7\\\"\"\9\"\\\"1.5\\\"\"\9\"\\\"9223372036854775807\\\"\"\9\"\\\"-9223372036854775808\\\"\"" |
| KNOWN | STDOUT_DIFF | `17_format` | 1 | line 39: ref="  \"42\"\9\"-7\"\9\"0x1.8p+0\"\9\"9223372036854775807\"\9\"0x8000000000000000\"" got="  \"\\\"42\\\"\"\9\"\\\"-7\\\"\"\9\"\\\"1.5\\\"\"\9\"\\\"9223372036854775807\\\"\"\9\"\\\"-9223372036854775808\\\"\"" |
| KNOWN | STDOUT_DIFF | `17_format` | 2 | line 39: ref="  \"42\"\9\"-7\"\9\"0x1.8p+0\"\9\"9223372036854775807\"\9\"0x8000000000000000\"" got="  \"\\\"42\\\"\"\9\"\\\"-7\\\"\"\9\"\\\"1.5\\\"\"\9\"\\\"9223372036854775807\\\"\"\9\"\\\"-9223372036854775808\\\"\"" |
| KNOWN | STDOUT_DIFF | `17_format` | gc50 | line 39: ref="  \"42\"\9\"-7\"\9\"0x1.8p+0\"\9\"9223372036854775807\"\9\"0x8000000000000000\"" got="  \"\\\"42\\\"\"\9\"\\\"-7\\\"\"\9\"\\\"1.5\\\"\"\9\"\\\"9223372036854775807\\\"\"\9\"\\\"-9223372036854775808\\\"\"" |
| KNOWN | STDOUT_DIFF | `18_io` | 0 | line 15: ref="  \"3,7\"" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `18_io` | 1 | line 15: ref="  \"3,7\"" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `18_io` | 2 | line 15: ref="  \"3,7\"" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `18_io` | gc50 | line 15: ref="  \"3,7\"" got="  ERROR <string>" |
| KNOWN | STDOUT_DIFF | `23_stdlib_inventory` | 0 | line 1: ref="[assert=function collectgarbage=function dofile=function error=function getmetatable=function ipairs=function load=function loadfile=function next=function pairs=function pcall=function print=function rawequal=function rawget=function rawlen=function rawset=function require=function sel |
| KNOWN | STDOUT_DIFF | `23_stdlib_inventory` | 1 | line 1: ref="[assert=function collectgarbage=function dofile=function error=function getmetatable=function ipairs=function load=function loadfile=function next=function pairs=function pcall=function print=function rawequal=function rawget=function rawlen=function rawset=function require=function sel |
| KNOWN | STDOUT_DIFF | `23_stdlib_inventory` | 2 | line 1: ref="[assert=function collectgarbage=function dofile=function error=function getmetatable=function ipairs=function load=function loadfile=function next=function pairs=function pcall=function print=function rawequal=function rawget=function rawlen=function rawset=function require=function sel |
| KNOWN | STDOUT_DIFF | `23_stdlib_inventory` | gc50 | line 1: ref="[assert=function collectgarbage=function dofile=function error=function getmetatable=function ipairs=function load=function loadfile=function next=function pairs=function pcall=function print=function rawequal=function rawget=function rawlen=function rawset=function require=function sel |
| KNOWN | COMPILE_ERROR | `24_close_multi` | 0 | compile exit 1 stdout:  stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/corpus/valid/24_close_multi.lua:4:1: semantic: to-be-closed variable must have a value |
| KNOWN | COMPILE_ERROR | `24_close_multi` | 1 | compile exit 1 stdout:  stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/corpus/valid/24_close_multi.lua:4:1: semantic: to-be-closed variable must have a value |
| KNOWN | COMPILE_ERROR | `24_close_multi` | 2 | compile exit 1 stdout:  stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/corpus/valid/24_close_multi.lua:4:1: semantic: to-be-closed variable must have a value |
| KNOWN | COMPILE_ERROR | `24_close_multi` | gc50 | compile exit 1 stdout:  stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/corpus/valid/24_close_multi.lua:4:1: semantic: to-be-closed variable must have a value |
| KNOWN | STDOUT_DIFF | `25_official` | 0 | line 2: ref="  \"-a-b-c-d-\"\0095" got="  \"-a--b--c-d-\"\0097" |
| KNOWN | STDOUT_DIFF | `25_official` | 1 | line 2: ref="  \"-a-b-c-d-\"\0095" got="  \"-a--b--c-d-\"\0097" |
| KNOWN | STDOUT_DIFF | `25_official` | 2 | line 2: ref="  \"-a-b-c-d-\"\0095" got="  \"-a--b--c-d-\"\0097" |
| KNOWN | STDOUT_DIFF | `25_official` | gc50 | line 2: ref="  \"-a-b-c-d-\"\0095" got="  \"-a--b--c-d-\"\0097" |

