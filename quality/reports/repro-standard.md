# Inherited findings: minimal reproductions

- Pins: product `2f35570`; trees: current=`/home/runner/work/TermLib/TermLib/quality/.work/luanc`; oracle `lua5.4`
- Result: **48 checks, 3 pass, 45 known failures, 0 new**

| Verdict | QA | Tree | Level | Status | Detail |
| --- | --- | --- | --- | --- | --- |
| KNOWN | QA-001 | current | O0 | CRASH | signal 6 (reference exit 0) |
| KNOWN | QA-001 | current | O1 | CRASH | signal 6 (reference exit 0) |
| KNOWN | QA-001 | current | O2 | CRASH | signal 6 (reference exit 0) |
| KNOWN | QA-002 | current | O0 | STDOUT_DIFF | line 1: ref="0x1.8p+0 42 true" got="\"1.5\" \"42\" \"true\"" |
| KNOWN | QA-002 | current | O1 | STDOUT_DIFF | line 1: ref="0x1.8p+0 42 true" got="\"1.5\" \"42\" \"true\"" |
| KNOWN | QA-002 | current | O2 | STDOUT_DIFF | line 1: ref="0x1.8p+0 42 true" got="\"1.5\" \"42\" \"true\"" |
| PASS | QA-003 | current | O0 | OK |  |
| PASS | QA-003 | current | O1 | OK |  |
| PASS | QA-003 | current | O2 | OK |  |
| KNOWN | QA-004 | current | O0 | STDOUT_DIFF | line 1: ref="true" got="false" |
| KNOWN | QA-004 | current | O1 | STDOUT_DIFF | line 1: ref="true" got="false" |
| KNOWN | QA-004 | current | O2 | STDOUT_DIFF | line 1: ref="true" got="false" |
| KNOWN | QA-005 | current | O0 | STDOUT_DIFF | line 1: ref="boolean\9true" got="number\0090" |
| KNOWN | QA-005 | current | O1 | STDOUT_DIFF | line 1: ref="boolean\9true" got="number\0090" |
| KNOWN | QA-005 | current | O2 | STDOUT_DIFF | line 1: ref="boolean\9true" got="number\0090" |
| KNOWN | QA-006 | current | O0 | STDOUT_DIFF | line 1: ref="missing:\9" got="missing:\9warn,string.pack,string.packsize,string.unpack,table.move,math.sin,math.ult,io.tmpfile,os.setlocale" |
| KNOWN | QA-006 | current | O1 | STDOUT_DIFF | line 1: ref="missing:\9" got="missing:\9warn,string.pack,string.packsize,string.unpack,table.move,math.sin,math.ult,io.tmpfile,os.setlocale" |
| KNOWN | QA-006 | current | O2 | STDOUT_DIFF | line 1: ref="missing:\9" got="missing:\9warn,string.pack,string.packsize,string.unpack,table.move,math.sin,math.ult,io.tmpfile,os.setlocale" |
| KNOWN | QA-007 | current | O0 | STDOUT_DIFF | line 1: ref="3" got="" |
| KNOWN | QA-007 | current | O1 | STDOUT_DIFF | line 1: ref="3" got="" |
| KNOWN | QA-007 | current | O2 | STDOUT_DIFF | line 1: ref="3" got="" |
| KNOWN | QA-008 | current | O0 | STDOUT_DIFF | line 1: ref="table\0091970" got="string\9*t" |
| KNOWN | QA-008 | current | O1 | STDOUT_DIFF | line 1: ref="table\0091970" got="string\9*t" |
| KNOWN | QA-008 | current | O2 | STDOUT_DIFF | line 1: ref="table\0091970" got="string\9*t" |
| KNOWN | QA-009 | current | O0 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-009 | current | O1 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-009 | current | O2 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-010 | current | O0 | DIAG_NO_COL | luanc: @/home/runner/work/TermLib/TermLib/quality/repro/cases/QA-010.lua:206: semantic: too many local variables (limit is 200) |
| KNOWN | QA-010 | current | O1 | DIAG_NO_COL | luanc: @/home/runner/work/TermLib/TermLib/quality/repro/cases/QA-010.lua:206: semantic: too many local variables (limit is 200) |
| KNOWN | QA-010 | current | O2 | DIAG_NO_COL | luanc: @/home/runner/work/TermLib/TermLib/quality/repro/cases/QA-010.lua:206: semantic: too many local variables (limit is 200) |
| KNOWN | QA-011 | current | O0 | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/repro/cases/QA-011.lua:6:1: semantic: to-be-closed variable must have a value |
| KNOWN | QA-011 | current | O1 | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/repro/cases/QA-011.lua:6:1: semantic: to-be-closed variable must have a value |
| KNOWN | QA-011 | current | O2 | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/repro/cases/QA-011.lua:6:1: semantic: to-be-closed variable must have a value |
| KNOWN | QA-012 | current | O0 | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/repro/cases/QA-012.lua:5:19: semantic: module 'utf8' not found |
| KNOWN | QA-012 | current | O1 | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/repro/cases/QA-012.lua:5:19: semantic: module 'utf8' not found |
| KNOWN | QA-012 | current | O2 | COMPILE_ERROR | compile exit 1 stdout: stderr: luanc: @/home/runner/work/TermLib/TermLib/quality/repro/cases/QA-012.lua:5:19: semantic: module 'utf8' not found |
| KNOWN | QA-013 | current | O0 | STDOUT_DIFF | line 1: ref="-a-b-c-d-\0095" got="-a--b--c-d-\0097" |
| KNOWN | QA-013 | current | O1 | STDOUT_DIFF | line 1: ref="-a-b-c-d-\0095" got="-a--b--c-d-\0097" |
| KNOWN | QA-013 | current | O2 | STDOUT_DIFF | line 1: ref="-a-b-c-d-\0095" got="-a--b--c-d-\0097" |
| KNOWN | QA-014 | current | O0 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-014 | current | O1 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-014 | current | O2 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-015 | current | O0 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-015 | current | O1 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-015 | current | O2 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-016 | current | O0 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-016 | current | O1 | STDOUT_DIFF | line 1: ref="false" got="true" |
| KNOWN | QA-016 | current | O2 | STDOUT_DIFF | line 1: ref="false" got="true" |
