-- LOVE Native project manifest for the L3 fixture (threads).
--
-- worker.lua and failing.lua are pinned: they are never required statically,
-- only loaded by love.thread at run time, so the build must include them even
-- though the graph does not reach them.
return {
  format = "luanc-love-project",
  version = 1,
  name = "love_native_l3",
  entry = "main.lua",
  modules = { "main.lua", "worker.lua", "failing.lua" },
  engine = {
    love = "11.5",
    love_commit = "6eb8d546736d5915a8b5af30b2cf33456dfdcb1a",
    snippets = "auto",
  },
  runtime = { mode = "strict" },
  target = { os = "linux", arch = "x86_64" },
  optimize = 1,
}
