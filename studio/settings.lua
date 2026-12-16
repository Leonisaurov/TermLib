-- Studio persistent settings and session.
--
-- Stored as a small Lua table next to the project's build state
-- (<project>/.luamake/studio.lua) or at $STUDIO_SETTINGS when set. Keeping it
-- per project makes concurrent Studio runs and PTY tests independent and never
-- touches the user's home configuration.
--
-- A missing, unreadable or corrupted file is an empty configuration: Studio
-- always starts. Only known fields with the right types are accepted, so a
-- hostile file cannot inject code or break the editor.

local util = require("termlib.util")

local M = {}

function M.path(project_dir)
  local explicit = os.getenv("STUDIO_SETTINGS")
  if explicit and explicit ~= "" then return explicit end
  return util.join(project_dir or ".", ".luamake/studio.lua")
end

local function load_chunk(path)
  local chunk, err
  if setfenv then
    chunk, err = loadfile(path)
    if chunk then setfenv(chunk, {}) end
  else
    chunk, err = loadfile(path, "t", {})
  end
  if not chunk then return nil, err end
  local ok, value = pcall(chunk)
  if not ok then return nil, value end
  return value
end

--- Read the settings; defaults plus only well-typed known fields.
function M.load(path)
  local out = { theme = 1, active = 1, files = {}, cursors = {} }
  local value = load_chunk(path or M.path())
  if type(value) ~= "table" then return out end
  if type(value.theme) == "number" then out.theme = math.floor(value.theme) end
  if type(value.active) == "number" then out.active = math.floor(value.active) end
  if type(value.files) == "table" then
    for _, file in ipairs(value.files) do
      if type(file) == "string" and file ~= "" then out.files[#out.files + 1] = file end
    end
  end
  if type(value.cursors) == "table" then
    for file, position in pairs(value.cursors) do
      if type(file) == "string" and type(position) == "table"
        and type(position[1]) == "number" and type(position[2]) == "number" then
        out.cursors[file] = {
          math.max(1, math.floor(position[1])),
          math.max(1, math.floor(position[2])),
        }
      end
    end
  end
  return out
end

local function serialize(value, indent)
  indent = indent or ""
  if type(value) == "string" then return string.format("%q", value) end
  if type(value) == "number" then return tostring(value) end
  if type(value) == "table" then
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = { "{" }
    for _, key in ipairs(keys) do
      local key_text = type(key) == "string" and string.format("[%q]", key)
        or "[" .. tostring(key) .. "]"
      parts[#parts + 1] = indent .. "  " .. key_text .. " = "
        .. serialize(value[key], indent .. "  ") .. ","
    end
    parts[#parts + 1] = indent .. "}"
    return table.concat(parts, "\n")
  end
  return "nil"
end
M.serialize = serialize

--- Write the settings atomically: an interrupted save never leaves a
-- half-written file that the next start would reject.
function M.save(settings, path)
  path = path or M.path()
  local dir = util.dirname(path)
  if dir and dir ~= "" and dir ~= "." then
    os.execute("mkdir -p " .. util.shell_quote(dir))
  end
  local tmp = path .. ".tmp"
  local file = io.open(tmp, "wb")
  if not file then return nil, "cannot write " .. tmp end
  file:write("-- TermLib Studio settings (generated)\nreturn ", serialize(settings), "\n")
  file:close()
  local ok, err = os.rename(tmp, path)
  if not ok then
    os.remove(tmp)
    return nil, err
  end
  return path
end

return M
