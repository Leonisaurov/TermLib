# Greeter reference project

A compact multi-module LuaMake project: a library target (`greeter_core`),
a CLI binary, a test target, a configuration asset and a package archive.

```sh
# from the TermLib repository root
lua bin/luamake -P examples/reference/greeter build
lua bin/luamake -P examples/reference/greeter run
lua bin/luamake -P examples/reference/greeter test
lua bin/luamake -P examples/reference/greeter package
```

The package archive contains `xmake.lua`, `main.lua`, `src/`, `tests/`,
`greeter.conf` and `README.md`; unpack it elsewhere and run
`lua <repo>/bin/luamake build && lua <repo>/bin/luamake run` to verify
relocation. Change `greeter.conf` or `src/greeter/format.lua` and rebuild to
exercise incremental invalidation.

## Optional LuaNC backend

LuaNC stays opt-in and reuses LuaMake's existing structured manifest flow:

```sh
lua bin/luamake -P examples/reference/greeter --lua-backend=luanc --luanc=/path/to/luanc run
```

With a native TermLib distribution prefix, `LUA=/prefix/bin/luanc-run` runs
the same project through the native LuaNC runtime (exercised by
`tools/dist_native_check.sh` in CI).
