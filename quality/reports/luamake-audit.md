# LuaMake independent audit

- Pins: product `2f35570`, LuaNC `ec99150`; `xmake` on PATH: false
- Result: **12 checks, 11 pass, 0 fail, 1 skip**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `build.artifact` | rc=0 err= |
| PASS | `build.runs` | rc=0 out="v=1\ " |
| PASS | `incremental.first` | compiler calls=2 |
| PASS | `incremental.noop` | compiler calls=0, mtime 1797839186 -> 1797839186 |
| PASS | `incremental.source` | compiler calls=1 out="v=2\ " |
| PASS | `incremental.header` | compiler calls=2 util objects=1 |
| PASS | `parallel.j4` | rc=0 out="v=2\ " |
| PASS | `clean` |  |
| PASS | `install.uninstall` | install=0 present=true uninstall=0 removed=true |
| PASS | `cancelled.then.build` | rc=0 out="v=2\ " |
| PASS | `reproducible.binary` | 39eb6fdc44d39c26 vs 39eb6fdc44d39c26 |
| SKIP | `xmake.differential` | xmake not installed (CI deep profile installs it) |
