# Differential fuzz report (valid)
- Seed range: 1..50; levels: 0,1,2; GC stress: 50
- Pins: product `2f35570`, LuaNC `ec99150`
- Result: **202 runs, 6 failed**

| Status | Seed | Level | Detail |
| --- | --- | --- | --- |
| COMPILE_ERROR | 41 | 0 | compile exit 1 stdout:  stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/tmp/fuzz-valid-557d14bad470-1/p_41.lua: semantic: function or expression needs too many registers |
| REDUCED | 41 | 0 | 9915 -> 6129 bytes in 219 probes: /home/runner/work/TermLib/TermLib/quality/.work/tmp/fuzz-valid-557d14bad470-1/min_41_O0.lua |
| COMPILE_ERROR | 41 | 1 | compile exit 1 stdout:  stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/tmp/fuzz-valid-557d14bad470-1/p_41.lua: semantic: function or expression needs too many registers |
| REDUCED | 41 | 1 | 9915 -> 6129 bytes in 219 probes: /home/runner/work/TermLib/TermLib/quality/.work/tmp/fuzz-valid-557d14bad470-1/min_41_O1.lua |
| COMPILE_ERROR | 41 | 2 | compile exit 1 stdout:  stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/.work/tmp/fuzz-valid-557d14bad470-1/p_41.lua: semantic: function or expression needs too many registers |
| REDUCED | 41 | 2 | 9915 -> 6129 bytes in 219 probes: /home/runner/work/TermLib/TermLib/quality/.work/tmp/fuzz-valid-557d14bad470-1/min_41_O2.lua |
