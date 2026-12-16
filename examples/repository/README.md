# Local demo package repository

An authentic, reproducible package repository for the luamake package
manager. It is never published; it exists to exercise the manager end to end.

## Layout

```
packages/<name>/<version>/     directory packages (luamake.pkg + sources)
  acme.color   1.0.0 1.1.0 2.0.0   pure-Lua library (2.0 is a breaking major)
  acme.solar   1.0.0 1.1.0         TermLib theme (1.1 needs acme.color 2.x)
  acme.gauge   1.0.0              TermLib widget (acme.color 1.x only)
  acme.plugin  1.0.0              TermLib plugin descriptor
sources/                      packed into the repository by the demo
  acme.native/                C library + Xmake-style source definition
  acme.rule/                  luamake extension module
  acme.archive/               pure-Lua library shipped as a tar.gz
tools/validate.lua            validate every manifest of a package tree
tools/deps.lua                dependency resolution with the real resolver
tools/pack.lua                pack a tree into archives + index.lua (SHA-256)
demo.lua                      the automated 12-step demonstration
consumer/                     the small hand-run example
index.lua                     metadata for the simple consumer demo
```

## Quick example

Run it from the repository root:

```sh
lua bin/luamake -P examples/repository/consumer build
LUA_PATH="$PWD/src/?.lua;$PWD/src/?/init.lua;;" examples/repository/consumer/build/bin/demo
```

Inspect, update and remove the installed packages:

```sh
lua bin/luamake -P examples/repository/consumer pkg list
lua bin/luamake -P examples/repository/consumer pkg remove acme.gauge
```

## The full demonstration

```sh
lua examples/repository/demo.lua
```

It assembles a repository under `build/repository-demo`, serves it over HTTP
on `127.0.0.1` (a local `python3 -m http.server`, never exposed), and drives
the real `luamake` CLI through twelve asserted steps: preparation and
publication, download (including an interrupted transfer), integrity
verification (a tampered archive is rejected), transitive resolution,
installation (framework, apps, native C library, luamake extension,
concurrent clients on one cache), lockfile generation and reuse, update,
controlled downgrade, optional dependencies, version conflicts, offline
reinstall, and uninstall. It needs `python3`, `curl`, `sqlite3`, `cc` and
`ar` (the native package compiles with the system compiler). It exits 1 if
any assertion fails.

Two channels are used on purpose: the HTTP repository carries archives
(`index.lua` + `sha256`), while the Xmake-style source definition of the C
library is read from a local directory channel, because source definitions
are only discovered in local repositories. The C library's own source archive
is still downloaded over HTTP.

## Consumer acceptance (what the demo proves)

1. **Framework + theme/widget + application, without the development
   checkout.** Install TermLib into a prefix (`lua bin/luamake install
   PREFIX termlib`), install `acme.solar`/`acme.gauge` and `dbexplorer` or
   `logviewer` from a repository, then run with `LUA_PATH` pointing only at
   the installed package directories:

   ```sh
   LUA_PATH='<pkgs>/termlib-0.4.0/src/?.lua;<pkgs>/termlib-0.4.0/src/?/init.lua;<pkgs>/logviewer-0.1.0/?.lua;;' \
     lua <pkgs>/logviewer-0.1.0/main.lua app.log
   ```

   The demo constructs the installed applications on a headless terminal
   and renders the widget through `termlib.plugin`, all from installed
   packages.

2. **Native library + luamake extension.** A project declares
   `add_requires("acme.native")`; the package is a C library that luamake
   builds during install (headers and `libacme_native.a` in the package
   prefix), and `add_packages` supplies the include/link flags. A second
   project installs `acme.rule` and `add_moduledirs()` the installed module
   directory, so `on_config("acme.tools.configure")` runs from the package.
   The demo builds the C program, executes it, and asserts the extension
   output.

## Author tools

```sh
lua examples/repository/tools/validate.lua examples/repository/packages
lua examples/repository/tools/deps.lua build/repository-demo/http acme.solar 1.0.0
lua examples/repository/tools/pack.lua <packages-dir> <repo-dir>
```

- `validate` checks name/version against the directory, semantic versions,
  descriptions, existing includedirs and parseable dependencies.
- `deps` runs the real resolver against a packed repository and prints the
  resolved graph (nothing is installed).
- `pack` writes deterministic `tar.gz` archives (sorted entries, fixed
  mtime/owner) plus `index.lua` with the SHA-256 and dependencies of each
  package.

## Integrity, authenticity and trust

The index pins every archive by SHA-256, so a corrupted or substituted
archive is rejected. That is **integrity**, not **authenticity**: anyone who
can write the repository can rewrite both the archive and its hash. There is
no signature or key here, so the repository is trusted exactly as much as the
directory or server it comes from. Recipes are Lua code executed during
install: this repository runs them only from local sources, and a remote
repository would need an isolated environment, not just a separate process.
