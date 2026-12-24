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
