# Licenses and provenance

The SDK itself is part of TermLib and follows the repository license.  Every
vendored or referenced component keeps its own license.

| Component | Version / commit | License | Where |
| --- | --- | --- | --- |
| LuaFileSystem | 1.9.0, `146ab45` | MIT | `vendor/luafilesystem/` (source, LICENSE, PROVENANCE.md) |
| LPeg | 1.1.0, `759d3d7` | MIT (Lua.org, PUC-Rio) | `vendor/lpeg/` (source, lpeg.html license section, PROVENANCE.md) |
| LÖVE | 11.5, `6eb8d54` (and 12.0-dev `ad0304f` as the medium-term target) | zlib | only referenced by `LOVE_NATIVE.md` and `love/`; nothing copied |
| Megasource dependencies | zlib 1.3.1, Lua 5.1.5, LuaJIT 2.1, ogg 1.3.2, vorbis 1.3.5, theora 1.1.1, freetype 2.13.2, SDL2 2.28.5, SDL3 3.4.10, OpenAL-soft 1.24.3, libmodplug 0.8.8.4 | each project's own | only referenced by `LOVE_NATIVE.md`; nothing copied |

Rules for future additions:

- Vendor unmodified upstream sources with their license and a provenance
  note (repository, commit, files, any local change).
- Never relicense a vendored component.
- LÖVE Native builds must keep LÖVE's license notice and the notices of
  every bundled dependency; `LOVE_NATIVE.md` records the pinned versions.
