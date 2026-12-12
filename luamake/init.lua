-- luamake: a build tool written entirely in Lua (no C core, unlike xmake).
-- It evaluates xmake.lua style project files and builds pure-Lua projects.

local M = { version = "0.3.0" }

function M.run(argv)
  return require("luamake.cli").run(argv)
end

return M
