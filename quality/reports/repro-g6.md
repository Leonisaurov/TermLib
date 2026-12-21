# Inherited findings: minimal reproductions

- Pins: product `50a1233`; trees: G6=`/home/leonisauro/Develop/Lua/TermLib-quality/quality/.work/luanc`; oracle `lua5.4`
- Result: **16 checks, 1 pass, 0 known failures, 0 new**

| Verdict | QA | Tree | Level | Status | Detail |
| --- | --- | --- | --- | --- | --- |
| CRASH | QA-001 | G6 | O1 | CRASH | signal 6 (reference exit 0) |
| STDOUT_DIFF | QA-002 | G6 | O1 | STDOUT_DIFF | line 1: ref="0x1.8p+0 42 true" got="\"1.5\" \"42\" \"true\"" |
| PASS | QA-003 | G6 | O1 | OK |  |
| STDOUT_DIFF | QA-004 | G6 | O1 | STDOUT_DIFF | line 1: ref="true" got="false" |
| STDOUT_DIFF | QA-005 | G6 | O1 | STDOUT_DIFF | line 1: ref="boolean\9true" got="number\0090" |
| STDOUT_DIFF | QA-006 | G6 | O1 | STDOUT_DIFF | line 1: ref="missing:\9" got="missing:\9warn,string.pack,string.packsize,string.unpack,table.move,math.sin,math.ult,io.tmpfile,os.setlocale" |
| STDOUT_DIFF | QA-007 | G6 | O1 | STDOUT_DIFF | line 1: ref="3" got="" |
| STDOUT_DIFF | QA-008 | G6 | O1 | STDOUT_DIFF | line 1: ref="table\0091970" got="string\9*t" |
| STDOUT_DIFF | QA-009 | G6 | O1 | STDOUT_DIFF | line 1: ref="false" got="true" |
| DIAG_NO_COL | QA-010 | G6 | O1 | DIAG_NO_COL | luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/repro/cases/QA-010.lua:206: semantic: too many local variables (limit is 200) |
| COMPILE_ERROR | QA-011 | G6 | O1 | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/repro/cases/QA-011.lua:6:1: semantic: to-be-closed variable must have a value |
| COMPILE_ERROR | QA-012 | G6 | O1 | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/leonisauro/Develop/Lua/TermLib-quality/quality/repro/cases/QA-012.lua:5:19: semantic: module 'utf8' not found |
| STDOUT_DIFF | QA-013 | G6 | O1 | STDOUT_DIFF | line 1: ref="-a-b-c-d-\0095" got="-a--b--c-d-\0097" |
| STDOUT_DIFF | QA-014 | G6 | O1 | STDOUT_DIFF | line 1: ref="false" got="true" |
| STDOUT_DIFF | QA-015 | G6 | O1 | STDOUT_DIFF | line 1: ref="false" got="true" |
| STDOUT_DIFF | QA-016 | G6 | O1 | STDOUT_DIFF | line 1: ref="false" got="true" |
