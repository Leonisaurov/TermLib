# Installing LuaNC

The distribution is a prefix tree: extract the tarball directly into the
prefix where it should live (no absolute path is baked into the binary, so
the prefix can be moved afterwards).

```sh
mkdir -p "$PREFIX"
tar -xzf luanc-<version>-<platform>.tar.gz -C "$PREFIX"
export PATH="$PREFIX/bin:$PATH"
luanc version
```

`PREFIX` can be `~/.local`, `/usr/local`, or any directory. The native CLI
finds its C runtime sources relative to itself
(`$PREFIX/share/luanc/runtime`), so `LUANC_RUNTIME_DIR` is not needed for
an installed tree.

## What is installed

| Path | Contents |
| --- | --- |
| `bin/luanc` | native CLI (no Lua interpreter needed) |
| `bin/luanc-run` | launcher for build tools that need one executable name (`LUA=.../luanc-run`) |
| `share/luanc/runtime/` | C runtime sources and headers used when compiling |
| `share/luanc/lib/src/` | compiler library sources (rebuild or embed the CLI) |
| `share/luanc/lib/tools/luanc.lua` | CLI entry source |
| `share/luanc/examples/` | example programs |
| `share/luanc/docs/` | README, this file, contracts, limitations, decisions |
| `share/luanc/VERSION` | version |
| `share/luanc/ABI` | dynamic ABI, runtime signature, platform |
| `share/luanc/MANIFEST` | every installed file |
| `share/luanc/SHA256SUMS` | checksums of every installed file |

Verify the contents before using them:

```sh
cd "$PREFIX" && sha256sum -c share/luanc/SHA256SUMS
```

## Requirements

- Linux x86-64 is the validated platform (the dynamic loader uses
  `dlopen`/`popen`); macOS is tested in CI for compilation and execution
  of the core, Windows is not validated.
- A C compiler (`cc`, `gcc` or `clang`) and a POSIX shell: generated
  programs and Native Dynamic modules are C code compiled at build time.
- Native Dynamic (`--aot=dynamic`) additionally needs `LUANC_BIN` to name
  the compiler at run time (`luanc` in `PATH`, or the absolute path) and
  a private module cache (the default under `~/.cache/luanc/dynamic`
  is created with mode 0700).

## Using it

```sh
luanc compile hello.lua -o hello && ./hello
luanc compile main.lua --aot=dynamic -o app   # load() compiles at run time
luanc run main.lua arg1 arg2                  # compile (cached) and run
luanc build luanc.project.lua                # project manifest
```

`bin/luanc-run` is the same as `luanc run`, as a single executable name:
build tools that quote their interpreter as one command (LuaMake's Lua
targets) can set `LUA="$PREFIX/bin/luanc-run"`.

## Rebuilding the CLI from the installed tree

The installed sources are complete enough to rebuild the CLI with the CLI
itself:

```sh
luanc compile "$PREFIX/share/luanc/lib/tools/luanc.lua" \
  --root "$PREFIX/share/luanc/lib/src" -o /tmp/luanc-rebuilt
/tmp/luanc-rebuilt version
```

## Uninstalling

Every installed file is listed in `share/luanc/MANIFEST`:

```sh
cd "$PREFIX"
while read -r f; do rm -f "$f"; done < share/luanc/MANIFEST
find share/luanc bin -type d -empty -delete 2>/dev/null || true
rm -f share/luanc/MANIFEST share/luanc/SHA256SUMS
```

Or simply remove `bin/luanc` and `share/luanc` if the prefix belongs to
LuaNC alone. Nothing is written outside the prefix.
