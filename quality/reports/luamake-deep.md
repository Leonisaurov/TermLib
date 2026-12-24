# LuaMake independent audit

- Pins: product `2f35570`, LuaNC `ec99150`; `xmake` on PATH: true
- Result: **12 checks, 12 pass, 0 fail, 0 skip**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `build.artifact` | rc=0 err= |
| PASS | `build.runs` | rc=0 out="v=1\ " |
| PASS | `incremental.first` | compiler calls=2 |
| PASS | `incremental.noop` | compiler calls=0, mtime 1797839813 -> 1797839813 |
| PASS | `incremental.source` | compiler calls=1 out="v=2\ " |
| PASS | `incremental.header` | compiler calls=2 util objects=1 |
| PASS | `parallel.j4` | rc=0 out="v=2\ " |
| PASS | `clean` |  |
| PASS | `install.uninstall` | install=0 present=true uninstall=0 removed=true |
| PASS | `cancelled.then.build` | rc=0 out="v=2\ " |
| PASS | `reproducible.binary` | 39eb6fdc44d39c26 vs 39eb6fdc44d39c26 |
| PASS | `xmake.differential` | xmake=0/0/0 luamake=0/0 xv=7 lv=7 err=[0mchecking for platform ... [38;5;2;1mlinux (x86_64)[0m [0m[38;5;2;1m[ 19%]:[0m [38;5;5;1m<app>[0m compiling.release src/main.c[0m [0m[38;5;2;1m[ 38 |
