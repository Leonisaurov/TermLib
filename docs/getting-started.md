# Getting started

The practical paths through TermLib, LuaMake (the build tool) and LuaNC (the
native Lua compiler). Every command below is the one the project uses in its
own scripts and CI; paths are relative to this repository unless said
otherwise.

## 1. Install TermLib (conventional)

TermLib is pure Lua and runs on Lua 5.1-5.5 or LuaJIT.

```sh
lua bin/luamake install            # default prefix ~/.local
lua bin/luamake uninstall
```

From a source archive (`build/dist/termlib-<version>.tar.gz`):

```sh
lua tools/dist.lua package        # build both source candidates
lua tools/dist.lua install PREFIX # luamake + its sources under PREFIX
lua tools/dist.lua uninstall PREFIX
```

As a LuaRock (see `docs/distribution.md` for the isolated-tree recipe):

```sh
lua tools/gen_rockspec.lua 0.5.0
luarocks --tree ./rocks --lua-version 5.4 make termlib-0.5.0-1.rockspec
```

## 2. Install TermLib Native

TermLib Native is a separate artifact: native `luamake`, native `luanc`,
`luanc-run`, the six applications and the LuaNC runtime. It needs a C
compiler (`cc`) and the C headers of the target, because dynamic chunks are
compiled at run time; no Lua interpreter is needed to *use* it.

```sh
lua tools/dist.lua native                    # build/dist/termlib-native-<version>.tar.gz
tar -xzf build/dist/termlib-native-<version>.tar.gz
./termlib-native-<version>/bin/luamake-native-install install \
  termlib-native-<version> PREFIX
PREFIX/bin/luamake-native-install uninstall PREFIX
```

`tools/dist_native_check.sh` is the acceptance check CI runs: clean install,
relocation, C and Lua projects, a package from a local repository,
`luanc-run`, strict AOT, the six applications on a PTY and a complete
uninstall, with every Lua interpreter masked.

## 3. Create a Lua project

```sh
mkdir hello && cd hello
cat > xmake.lua <<'EOF'
set_project("hello")
set_version("0.1.0")
target("hello")
    set_kind("binary")
    add_files("main.lua")
EOF
printf 'print("hello from TermLib")\n' > main.lua
lua /path/to/TermLib/bin/luamake build
lua /path/to/TermLib/bin/luamake run
```

A C project is the same file with `add_files("main.c")` and a `main.c`.
`luamake -P hello build` works from any directory.

## 4. Compile to machine code

```sh
luanc compile main.lua -o hello          # strict AOT (default)
luanc compile main.lua -o hello -O2      # with the optimizer
luanc run main.lua                      # compile (cached) and run
luanc run main.lua arg1 arg2
luanc build luanc.project.lua           # a whole multi-module project
```

Through LuaMake, select the backend for Lua targets:

```sh
lua bin/luamake --lua-backend=luanc --luanc=/path/to/luanc build
lua bin/luamake --lua-backend=luanc --luanc-aot=dynamic --luanc-opt=2 run
```

or per target in `xmake.lua`:

```lua
target("hello")
    set_kind("binary")
    add_files("main.lua")
    set_lua_backend("luanc")
```

The default stays `lua` (or `luajit` with `--lua-backend=luajit`): the same
project runs through a conventional interpreter.

## 5. Manage dependencies and packages

```lua
add_repositories("path-or-url-of-a-repository")
add_requires("mypkg 1.0.0", "otherpkg", {configs = {shared = false}})

target("app")
    add_packages("mypkg")
```

```sh
lua bin/luamake pkg list        # installed packages
lua bin/luamake pkg update      # resolve again and update
lua bin/luamake pkg remove mypkg
lua bin/luamake pkg clean
```

Resolution writes `luamake.lock` next to the project; the lockfile pins
versions and source hashes and is reused offline. A local repository is
enough for development (`examples/repository` is a complete one, with a
12-step demo).

## 6. Run applications with Studio

```sh
lua studio/main.lua [PROJECT_DIR]
```

Studio opens a project directory, and `F1` lists its keys (build, run,
tests, git, search, diagnostics...). The native build of the same app is
`apps/studio` in the TermLib Native artifact.

## 7. Choose the LuaNC backend explicitly

| Goal | Flag |
| --- | --- |
| Keep the interpreter | `--lua-backend=lua` (default) or `--lua-backend=luajit` |
| Compile Lua targets with LuaNC | `--lua-backend=luanc --luanc[=PATH]` |
| Strict ahead-of-time | `--luanc-aot=strict` (the default AOT mode) |
| Native Dynamic | `--luanc-aot=dynamic` |
| Optimization | `--luanc-opt=0|1|2` |
| Module root | `--luanc-root=DIR` |

`set_lua_backend("luanc")` does the same per target.

## 8. Strict AOT vs Native Dynamic

- **Strict AOT**: the whole program, including every statically reachable
  `require`, is compiled before it runs. The executable needs nothing at run
  time: no compiler, no interpreter. `load`/`loadfile` of a non-literal chunk
  is rejected (the strict contract).
- **Native Dynamic**: statically resolvable chunks are still compiled ahead,
  but a chunk that can only be known at run time is compiled when it is
  loaded, into a native shared module executed in the same state. It needs
  the LuaNC compiler and the C runtime at run time (that is why TermLib
  Native ships both) and keeps a content-addressed module cache.

Use strict when everything is known at build time (apps, releases); use
dynamic when the program loads code at run time (plugins, generated code,
LuaMake itself).

## 9. Migrating an Xmake-compatible project

`luamake` reads `xmake.lua` directly: start with

```sh
lua bin/luamake -P your-project build
```

and fix what it reports. Most projects need nothing. The supported subset
and the known differences are in `docs/xmake-compatibility.md` and
`docs/xmake-reference.md`; a project that imports Xmake's own internal
modules is outside the compatibility subset (Xmake itself is the reference
implementation). The 30-repository corpus in `docs/external-projects.md`
records what real projects exercised.
