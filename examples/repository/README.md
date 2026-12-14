# Local demo package repository

An authentic, reproducible package repository consumed by `consumer/`. It is
never published; it exists to exercise the package manager end to end.

```
index.lua                         repository metadata
packages/acme.color/1.0.0/         pure-Lua library
packages/acme.solar/1.0.0/         TermLib theme extension (depends on acme.color)
packages/acme.gauge/1.0.0/         TermLib widget extension (depends on acme.color)
consumer/xmake.lua                add_repositories("..") + add_requires
consumer/main.lua                 loads the installed packages
```

Run it from the repository root:

```sh
lua5.5 bin/luamake -P examples/repository/consumer build
LUA_PATH="$PWD/src/?.lua;$PWD/src/?/init.lua;;" examples/repository/consumer/build/bin/demo
```

Expected output (the installed packages are loaded, `acme.color` arrives
transitively, and the TermLib widget renders when the framework is on the
path):

```
acme.color ansi:	"\27[36m"
acme.solar accent:	"\27[33m"
mixed channel:	128
gauge text:	[ 70%] #######...
```

Inspect, update and remove the installed packages:

```sh
lua5.5 bin/luamake -P examples/repository/consumer pkg list
lua5.5 bin/luamake -P examples/repository/consumer pkg remove acme.gauge
```

The repository is consumed offline: a local directory repository needs no
network. Packages are installed under `consumer/.luamake/packages/` and
resolved versions are recorded in `consumer/luamake.lock` (both are build
outputs, not tracked).
