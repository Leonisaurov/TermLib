# Native package format and distribution (I1.6)

Status: prototype.  Tool: `compiler/interop/tools/nativepack.lua`.
This format is designed to be a C-extension companion of LuaMake and
LuaRocks, not a replacement for either: LuaMake stays the package manager
and LuaRocks stays the ecosystem's rock format.

## 1. Package layout

```
hello-1.0.0/
  luanc.native.lua        -- manifest (Lua table, generated)
  include/hello.h         -- public headers
  lib/libhello.a          -- static artifact (optional)
  lib/libhello.so         -- shared artifact (optional)
```

## 2. Manifest

`luanc.native.lua` returns:

```lua
return {
  format = "luanc-native-1",
  name = "hello",
  version = "1.0.0",
  abi = 1,                         -- LNC_ABI_VERSION the artifact was built for
  platform = "linux-x86_64",
  toolchain = { cc = "gcc", sdk = "0.1.0", abi = 1 },
  dependencies = { "luanc-sdk >= 0.1" },
  headers = { "include/hello.h" },
  static = "lib/libhello.a",
  shared = nil,
  files = {
    { path = "include/hello.h", sha256 = "...", size = 1234 },
    { path = "lib/libhello.a", sha256 = "...", size = 5678 },
  },
}
```

Rules:

- `abi` must equal the SDK ABI version the consumer was built with; a
  consumer refuses a mismatch (the same rule Native Dynamic modules use).
- `platform` and `toolchain` make a package non-relocatable across
  architectures by accident: a package is selected for a target, never
  guessed.
- Every file in `files` is hashed; `verify` recomputes and fails on any
  mismatch or missing artifact.
- Header paths are relative to the package root and are the only include
  path a consumer needs.

## 3. Static vs shared

- **Static** (`lib/*.a`) is the default for self-contained AOT
  applications: the module is linked into the executable, there is no load
  step, and the executable has no new dynamic dependency.  The example
  `examples/lfs` compiles the module sources directly; a package consumer
  links the archive through `interop.modules[].ldflags`.
- **Shared** (`lib/*.so`) is for extensible applications that load modules
  later.  It needs the ABI check above plus the runtime signature check
  already used by Native Dynamic modules.  The loader path is roadmap
  (DISTRIBUTION.md §6), not implemented in I1.

## 4. Commands

```
lua5.4 compiler/interop/tools/nativepack.lua build hello.pkg.lua dist
lua5.4 compiler/interop/tools/nativepack.lua verify dist/hello-1.0.0
lua5.4 compiler/interop/tools/nativepack.lua pack dist/hello-1.0.0 hello.tar
```

`pack` produces a deterministic tar (sorted names, fixed mtime/owner), so
the same tree packs to the same bytes.

## 5. Integration with LuaMake / LuaRocks

- A rockspec's `build.modules` entry has `sources`, `incdirs`, `libraries`
  and `defines`.  A `luanc.native.lua` package is the *result* of that
  build, so a rock can ship both: the rockspec for source builds, the
  native package for AOT consumers.
- LuaMake's package lockfile records name/version; a native package adds
  `abi`, `platform` and `sha256`, which a lockfile can pin exactly.
- The compiler consumes a package through the manifest:
  `interop.modules = { { name = "hello", open = "luaopen_hello",
  include = { "dist/hello-1.0.0/include" },
  ldflags = { "dist/hello-1.0.0/lib/libhello.a" } } }`.
  No new package manager is introduced.

## 6. Roadmap

1. Shared-module loading with ABI + runtime signature checks.
2. `luanc-native.lock` pinning for LuaMake.
3. Cross-toolchain packages (platform/arch in the file name).
4. Reproducible package builds in CI and signature verification
   (integrity today is SHA-256, authenticity is not claimed).
