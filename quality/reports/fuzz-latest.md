# Differential fuzz report (invalid)
- Seed range: 100..139; levels: 0,1,2; GC stress: off
- Pins: TermLib `2f56c16`, LuaNC `34a754e`
- Result: **40 runs, 5 failed**

| Status | Seed | Level | Detail |
| --- | --- | --- | --- |
| BAD_DIAG | 105 | nil | luanc: @/tmp/opencode/fuzz-invalid-55bc9885c820-1/bad_105.lua:156: semantic: too many local variables (limit is 200) |
| BAD_DIAG | 111 | nil | luanc: @/tmp/opencode/fuzz-invalid-55bc9885c820-1/bad_111.lua:90: semantic: too many local variables (limit is 200) |
| BAD_DIAG | 119 | nil | luanc: @/tmp/opencode/fuzz-invalid-55bc9885c820-1/bad_119.lua:152: semantic: too many local variables (limit is 200) |
| BAD_DIAG | 125 | nil | luanc: @/tmp/opencode/fuzz-invalid-55bc9885c820-1/bad_125.lua:127: semantic: too many local variables (limit is 200) |
| BAD_DIAG | 133 | nil | luanc: @/tmp/opencode/fuzz-invalid-55bc9885c820-1/bad_133.lua:105: semantic: too many local variables (limit is 200) |
