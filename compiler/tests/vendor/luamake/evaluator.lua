-- luamake: the one place where Lua text is turned into a value.
--
-- Two very different things share the same syntax and must not share the same
-- trust:
--
--   * a user-provided build script (xmake.lua, luamake.pkg) is executable by
--     design -- the project is written in Lua -- and runs in its sandbox
--     environment;
--   * a serialized table (build cache, lockfile, repository index, install
--     results) is data: it is loaded as a text chunk in an EMPTY environment,
--     so it can never call a global or a library, and anything that is not a
--     plain table literal is rejected.
--
-- This module is the interface between LuaMake and the loading mechanism. A
-- native LuaMake keeps `load_script` on the dynamic backend (user scripts are
-- unknown at build time) while everything else can be compiled; replacing
-- this file's implementation is the whole integration point.

local M = {}

-- Lua 5.1 (and LuaJIT) have no load with a mode and an environment. The
-- capability test must be setfenv, not loadstring: Lua 5.2 still ships the
-- deprecated loadstring but has no setfenv, so choosing by loadstring would
-- silently run data chunks in the global environment.
local function load_text(text, name, env)
  local chunk, err
  if setfenv then
    chunk, err = loadstring(text, name)
    if chunk then setfenv(chunk, env) end
  else
    chunk, err = load(text, name, "t", env)
  end
  return chunk, err
end
M.load_text = load_text

--- Load a serialized table as data: text chunk, empty environment.
-- Returns the table, or nil and the reason. It never gains access to a
-- library; note that this removes capabilities, not the halting problem: a
-- hostile local file could still loop, and local files are already trusted.
function M.load_data(text, name)
  if text == nil then return nil, "empty" end
  local chunk, err = load_text(text, name or "=data", {})
  if not chunk then return nil, err or "syntax error" end
  local ok, value = pcall(chunk)
  if not ok then return nil, tostring(value) end
  if type(value) ~= "table" then return nil, "not a table" end
  return value
end

--- Load a user-provided script into its sandbox environment.
-- Returns the chunk, or nil and the error; the caller decides when to run it.
function M.load_script(path, env)
  local chunk, err
  if setfenv then
    chunk, err = loadfile(path)
    if chunk then setfenv(chunk, env) end
  else
    chunk, err = loadfile(path, "t", env)
  end
  return chunk, err
end

--- Parse a Lua file without running it (syntax check of build inputs).
-- Returns true or nil, error.
function M.check(path)
  local chunk, err = loadfile(path)
  if not chunk then return nil, err end
  return true
end

return M
