-- Studio: recognition of LOVE Native projects (experimental, opt-in).
--
-- A directory is a LOVE Native candidate when it carries the versioned
-- manifest (love.project.lua) or selects the framework in its xmake.lua.
-- Nothing is inferred from a lone main.lua: that is just a Lua file.

local util = require("termlib.util")

local M = {}

local function read(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local data = file:read("*a")
  file:close()
  return data
end

--- Why `dir` looks like a LOVE Native project, or nil.
function M.detect(dir)
  if util.exists(util.join(dir, "love.project.lua")) then return "love.project.lua" end
  local xmake = read(util.join(dir, "xmake.lua"))
  if xmake and xmake:find('set_framework%s*%(?%s*"love"') then
    return 'set_framework("love")'
  end
  return nil
end

return M
