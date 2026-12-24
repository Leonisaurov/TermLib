-- LOVE Native project manifest for the L2 fixture (format version 1).
--
-- The same schema as L1's: entry point, modules, assets (listed and hashed by
-- tools/love_aot.lua), engine identity and target.  The assets are generated
-- by make_assets.lua and shipped next to the executable, never embedded.
return {
  format = "luanc-love-project",
  version = 1,
  name = "love_native_l2",
  entry = "main.lua",
  -- Pinned: a new .lua in this directory (a tool, a draft) must not silently
  -- join the build.  L1 relies on the default discovery instead.
  modules = { "main.lua" },
  assets = {
    "assets/blip.wav",
    "assets/music.wav",
    "assets/sheet.png",
    "assets/sprites.png",
  },
  engine = {
    love = "11.5",
    love_commit = "6eb8d546736d5915a8b5af30b2cf33456dfdcb1a",
    snippets = "auto",
  },
  runtime = { mode = "strict" },
  target = { os = "linux", arch = "x86_64" },
  optimize = 1,
}
