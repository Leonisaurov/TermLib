# Provenance: lume

- Upstream: https://github.com/rxi/lume
- Commit: `98847e7812cf28d3d64b289b03fad71dc704547d` (shallow clone, 2026)
- License: MIT (see `LICENSE`)
- Files copied unmodified: `lume.lua` and `LICENSE`.
- Test suite: `test/test.lua` (moved to `test.lua`) and
  `test/util/tester.lua` (moved to `util/tester.lua`), same content.  The
  only adaptation is in the harness: `tester.lua` cannot read the Lua
  source of a line from an AOT executable (there is none on disk and the
  chunk name is truncated), so `getline` reports `?` when the file cannot
  be opened instead of erroring.  Nothing the suite tests is changed.
- The suite runs in Native Dynamic mode because `lume.dostring` calls
  `load`, which strict AOT does not provide.
