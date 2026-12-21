# Security and robustness audit

- Pins: product `50a1233` (main `2f56c16` + quality/), LuaNC `82073ee`
- Result: **15 checks, 15 pass, 0 fail, 0 skip**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `data.cannot.execute.deferred_call` | load_data=table executed=false marker=false |
| PASS | `data.cannot.execute.debug` | load_data=nil executed=false marker=false |
| PASS | `data.cannot.execute.require` | load_data=nil executed=false marker=false |
| PASS | `data.cannot.execute.direct_call` | load_data=nil executed=false marker=false |
| PASS | `data.cannot.execute.setmetatable` | load_data=nil executed=false marker=false |
| PASS | `data.plain.table.accepted` |  |
| PASS | `data.must.return.table` |  |
| PASS | `script.sandbox.env` | ok=true value=42 seen=false |
| PASS | `dyncache.created.private` | rc=0 mode="700" out="loaded\00942" |
| PASS | `dyncache.world.writable.refused` | rc=0 out="refused\9string\9false" |
| PASS | `dyncache.symlink.not.laundered` | rc=0 out="refused\9string\9false" |
| PASS | `dyncache.corrupt.rejected` | corrupted=2 rc=0 out="loaded\00942" |
| PASS | `dyncache.weird.path` | rc=0 out="loaded\00942" |
| PASS | `dyncache.concurrent.cold` | 4/4 loaded |
| PASS | `cli.secret.not.echoed` | rc=1 leaked=false |
