# Defensive binary/source fuzz suite

- Pins: product `133a110`, LuaNC `b9ef892`
- Seed: **20261224**; source mutations: **60**; binary mutations: **80**
- Result: **11 checks, 11 pass, 0 fail**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `seed.puc-binary` | 305 bytes |
| PASS | `seed.lncbin1` | rc=0 bytes=350 tag="LNCBIN1\0" |
| PASS | `seed.source-mutations` | generated 60 source mutations |
| PASS | `seed.binary-mutations` | 80 binary mutations |
| PASS | `source.compile` |  |
| PASS | `source.no-crash-or-hang` | rc=0 bytes=511 done="done\00960\9compiled\0097\9rejected\00953\9errors\0090" last_case=60 out_tail="case 46\|case 47\|case 48\|case 49\|case 50\|case 51\|case 52\|case 53\|case 54\|case 55\|case 56\|case 57\|case 58\|case 59\|case 60\|done\ |
| PASS | `binary.compile` |  |
| PASS | `binary.no-crash-or-hang` | rc=0 bytes=671 done="done\00980\9compiled\0099\9rejected\00971\9errors\0090" last_case=80 out_tail="case 66\|case 67\|case 68\|case 69\|case 70\|case 71\|case 72\|case 73\|case 74\|case 75\|case 76\|case 77\|case 78\|case 79\|case 80\|done\ |
| PASS | `cache-host.compile` |  |
| PASS | `cache-host.baseline` | cache	42 |
| PASS | `cache.metadata-mutations-safe` | 5 cache corruption cases handled |
