-- LOVE Native project manifest (format luanc-love-project, version 1).
--
-- This is the versioned, reproducible description of the L1 fixture: the
-- entry point, the Lua modules, the engine it runs on and the identity of the
-- build.  tools/love_aot.lua turns it into the AOT registry; the LÖVE source
-- tree itself is passed with --love (it is a checkout, not a vendored copy).
return {
  format = "luanc-love-project",
  version = 1,
  name = "love_native_l1",
  -- LÖVE's boot requires the module "main": the entry is always main.lua.
  entry = "main.lua",
  -- Omitted: every *.lua under this directory (sorted) is a module.  List
  -- them explicitly to pin the set.
  -- modules = { "main.lua" },
  -- Assets are shipped next to the executable, not embedded; they are listed
  -- and hashed so the build knows exactly what the project ships.
  -- assets = { "assets/ball.png" },
  engine = {
    love = "11.5",
    love_commit = "6eb8d546736d5915a8b5af30b2cf33456dfdcb1a",
    -- "auto" (default): every embedded snippet this LÖVE version has.
    snippets = "auto",
  },
  runtime = { mode = "strict" },
  target = { os = "linux", arch = "x86_64" },
  optimize = 1,
}
