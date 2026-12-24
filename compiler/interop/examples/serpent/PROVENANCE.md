# Provenance: serpent

- Upstream: https://github.com/pkulchenko/serpent
- Commit: `139fc18263bc5ffecc1729147891f1eb383046bf` (shallow clone, 2026)
- License: MIT (see `LICENSE`)
- Files copied unmodified: `src/serpent.lua` (as `serpent.lua`) and
  `LICENSE`.
- Adaptation: none to the library.  `main.lua` does not call
  `serpent.load`, which compiles the serialized text with `load` - strict
  AOT has no run-time compilation by design (Native Dynamic provides it);
  the round trip is checked by re-serializing instead.
