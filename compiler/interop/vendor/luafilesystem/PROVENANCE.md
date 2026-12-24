# Provenance: LuaFileSystem

- Upstream: https://github.com/lunarmodules/luafilesystem
- Commit: `146ab458e821cd7617892099fe8e6e399b46185c` (shallow clone, 2026)
- Version reported by the module: 1.9.0
- License: MIT (see `LICENSE`, kept verbatim)
- Files copied unmodified:
  - `src/lfs.c`
  - `src/lfs.h`
  - `tests/test.lua` (also copied to
    `compiler/interop/examples/lfs/test.lua` so the compiler can compile it
    as a project module)
  - `README.md`
  - `LICENSE`

No source change was made.  The module is compiled against the LuaNC SDK
headers; the only adaptation is the SDK's `FILE*` bridge documented in
`INTEGRATION.md`.
