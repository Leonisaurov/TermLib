-- Studio's explicit LuaNC backend selection.
--
-- LuaNC is opt-in: the default keeps the interpreter backend, and asking for
-- LuaNC without a compiler is a clear message, never a silent fallback.

local util = require("termlib.util")

local M = {}

M.CHOICES = { "lua", "luanc" }

--- The LuaNC compiler: $LUANC, or bin/luanc next to the LuaMake tree.
-- Returns the path, or nil plus why it is unavailable.
function M.find(root)
  local env = os.getenv("LUANC")
  if env and env ~= "" then
    if util.exists(env) then return env end
    return nil, "LUANC points to " .. env .. ", which does not exist"
  end
  local candidate = util.join(root or ".", "bin/luanc")
  if util.exists(candidate) then return candidate end
  return nil, "no luanc compiler ($LUANC or bin/luanc)"
end

--- Normalize a saved choice: anything unknown is the default backend.
function M.choice(value)
  if value == "luanc" then return "luanc" end
  return "lua"
end

--- CLI flags for a choice: none for the default backend, the two backend
-- flags for LuaNC, or nil plus a message when it is unavailable.
function M.flags(choice, root)
  if M.choice(choice) == "lua" then return {} end
  local compiler, err = M.find(root)
  if not compiler then
    return nil, "LuaNC backend unavailable: " .. (err or "no compiler")
  end
  return { "--lua-backend=luanc", "--luanc=" .. compiler }
end

--- The next choice when the user toggles: lua -> luanc -> lua.
function M.next(choice)
  return M.choice(choice) == "lua" and "luanc" or "lua"
end

return M
