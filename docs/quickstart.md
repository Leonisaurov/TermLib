# Quick start

A five-minute path from a clean checkout or source archive to a running
project, packaged app and Studio session. For subsystem details see
[getting-started](getting-started.md), [luamake](luamake.md) and
[studio](studio.md).

## 1. Get `luamake`

From a checkout:

```sh
lua bin/luamake --version        # luamake 0.5.0-dev
```

From a source archive (`build/dist/termlib-0.5.0-dev.tar.gz` or
`luamake-0.5.0-dev.tar.gz`; only Lua is required):

```sh
tar -xzf luamake-0.5.0-dev.tar.gz -C /tmp/termlib
lua /tmp/termlib/luamake-0.5.0-dev/bin/luamake --version
# or install it into any prefix (paths with spaces are supported):
lua /tmp/termlib/luamake-0.5.0-dev/tools/dist.lua install "$HOME/.local"
"$HOME/.local/bin/luamake" --version
lua /tmp/termlib/luamake-0.5.0-dev/tools/dist.lua uninstall "$HOME/.local"
```

The default backend is a conventional Lua interpreter. LuaNC
(`--lua-backend=luanc`) and Native LÖVE (`luamake love ...`) are separate,
experimental, opt-in tracks and are never enabled silently.

## 2. Create, build, run and test a project

```sh
lua bin/luamake init ~/src/hello
cd ~/src/hello
lua /path/to/TermLib/bin/luamake build
lua /path/to/TermLib/bin/luamake run      # prints: Hello, TermLib!
lua /path/to/TermLib/bin/luamake test
```

`init` writes `xmake.lua`, `main.lua`, `src/<name>.lua`, `tests/run.lua`
and a README. Edit `src/<name>.lua` and rebuild: only that target changes.

Inspect the project without building:

```sh
lua /path/to/TermLib/bin/luamake inspect
lua /path/to/TermLib/bin/luamake inspect --json
lua /path/to/TermLib/bin/luamake list --json
lua /path/to/TermLib/bin/luamake graph --json
```

## 3. Package and relocate

```sh
lua /path/to/TermLib/bin/luamake package   # build/hello-0.1.0.tar.gz
mkdir /tmp/hello-copy && tar -xzf build/hello-0.1.0.tar.gz -C /tmp/hello-copy
lua /path/to/TermLib/bin/luamake -P /tmp/hello-copy build
/tmp/hello-copy/build/bin/hello            # runs from its new location
```

## 4. Open in Studio

```sh
lua studio/main.lua ~/src/hello
```

`F1` shows keys: `F3` builds, `F4` runs the default binary, `F9` shows
diagnostics, `Ctrl-P` opens the palette (`test`, `new-project`,
`love-check`, `love-build`, `love-run`, `love-package`, ...), `Ctrl-Q` quits.
Studio uses LuaMake's project inspection instead of assuming a fixed target
name.

## 5. Where to go next

- Reference projects: [`examples/reference/`](../examples/reference/README.md)
  (multi-module [`greeter/`](../examples/reference/greeter/), TermLib TUI/CLI
  [`tasks/`](../examples/reference/tasks/), TermLib apps in `apps/`, Native
  LÖVE desktop example in `compiler/interop/examples/love_native2/`).
- Product budgets and security boundaries:
  [PRODUCT_BUDGETS](PRODUCT_BUDGETS.md) (`python3 tools/check_product_budgets.py`)
  and [SECURITY_BOUNDARIES](SECURITY_BOUNDARIES.md).
- Packages and local repositories: [`examples/repository/`](../examples/repository/README.md).
- Native LuaNC backend: [luanc.md](luanc.md); native LÖVE lifecycle and
  experimental status: [love-native.md](love-native.md).
- Distribution tracks and reproducibility: [distribution.md](distribution.md).
