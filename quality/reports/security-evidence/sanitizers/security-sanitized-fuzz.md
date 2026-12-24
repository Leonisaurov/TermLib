# Defensive binary/source fuzz suite

- Pins: product `e56c1ec`, LuaNC `007d5f4`
- Seed: **20261224**; source mutations: **24**; binary mutations: **32**
- Result: **11 checks, 9 pass, 2 fail**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `seed.puc-binary` | 305 bytes |
| FAIL | `seed.lncbin1` | rc=134 bytes=350 tag="LNCBIN1\0" |
| PASS | `seed.source-mutations` | generated 24 source mutations |
| PASS | `seed.binary-mutations` | 32 binary mutations |
| PASS | `source.compile` |  |
| PASS | `source.no-crash-or-hang` | rc=0 bytes=223 done="done\00924\9compiled\0095\9rejected\00919\9errors\0090" last_case=24 out_tail="case 10\|case 11\|case 12\|case 13\|case 14\|case 15\|case 16\|case 17\|case 18\|case 19\|case 20\|case 21\|case 22\|case 23\|case 24\|done\ |
| PASS | `binary.compile` |  |
| PASS | `binary.no-crash-or-hang` | rc=0 bytes=287 done="done\00932\9compiled\0092\9rejected\00930\9errors\0090" last_case=32 out_tail="case 18\|case 19\|case 20\|case 21\|case 22\|case 23\|case 24\|case 25\|case 26\|case 27\|case 28\|case 29\|case 30\|case 31\|case 32\|done\ |
| PASS | `cache-host.compile` |  |
| PASS | `cache-host.baseline` | cache	42 |
| FAIL | `cache.metadata-mutations-safe` | corrupt-hash rc=134 out="" err="AddressSanitizer:DEADLYSIGNAL\ =================================================================\ ==3126==ERROR: AddressSa" |
