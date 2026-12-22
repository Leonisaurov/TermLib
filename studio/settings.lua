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
  local out = { theme = 1, active = 1, backend = "lua", files = {}, cursors = {}, folds = {},
    keys = {}, layout = {} }
  local value = load_chunk(path or M.path())
  if type(value) ~= "table" then return out end
  if type(value.theme) == "number" then out.theme = math.floor(value.theme) end
  if type(value.active) == "number" then out.active = math.floor(value.active) end
  -- The Lua backend is an explicit choice, never inferred from the environment.
  if value.backend == "lua" or value.backend == "luanc" then out.backend = value.backend end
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
  -- Folds are per file: start line -> last hidden line, both positive and
  -- ordered. Anything else is dropped like every other unknown field.
  if type(value.folds) == "table" then
    for file, folds in pairs(value.folds) do
      if type(file) == "string" and type(folds) == "table" then
        local clean = {}
        for start, stop in pairs(folds) do
          if type(start) == "number" and type(stop) == "number"
            and start >= 1 and stop > start then
            clean[math.floor(start)] = math.floor(stop)
          end
        end
        if next(clean) then out.folds[file] = clean end
      end
    end
  end
  -- Bookmarks are per file: a sorted list of positive line numbers.
  out.bookmarks = {}
  if type(value.bookmarks) == "table" then
    for file, lines in pairs(value.bookmarks) do
      if type(file) == "string" and type(lines) == "table" then
        local clean = {}
        for _, line in ipairs(lines) do
          if type(line) == "number" and line >= 1 then clean[#clean + 1] = math.floor(line) end
        end
        if #clean > 0 then out.bookmarks[file] = clean end
      end
    end
  end
  -- Keybinding overrides: action name -> chord or list of chords. The action
  -- names are validated by Studio; here only the shape is checked.
  out.keys = {}
  if type(value.keys) == "table" then
    for action, chords in pairs(value.keys) do
      if type(action) == "string" and action:match("^[%w_]+$") then
        local list = {}
        local function add(chord)
          if type(chord) == "string" and chord:match("^[%w+%-_]+$") then
            list[#list + 1] = chord:lower()
          end
        end
        if type(chords) == "string" then
          add(chords)
        elseif type(chords) == "table" then
          for _, chord in ipairs(chords) do add(chord) end
        end
        if #list > 0 then out.keys[action] = list end
      end
    end
  end
  -- Panel layout: the split ratios of the main panes, clamped to a usable
  -- range so a corrupted file can never hide a panel.
  out.layout = {}
  if type(value.layout) == "table" then
    for _, name in ipairs({ "main", "right" }) do
      local ratio = value.layout[name]
      if type(ratio) == "number" then
        out.layout[name] = math.max(0.1, math.min(0.9, ratio))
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
function M.save(settings, path, header)
  path = path or M.path()
  local dir = util.dirname(path)
  if dir and dir ~= "" and dir ~= "." then
    os.execute("mkdir -p " .. util.shell_quote(dir))
  end
  local tmp = path .. ".tmp"
  local file = io.open(tmp, "wb")
  if not file then return nil, "cannot write " .. tmp end
  file:write("-- " .. (header or "TermLib Studio settings") .. " (generated)\nreturn ",
    serialize(settings), "\n")
  file:close()
  local ok, err = os.rename(tmp, path)
  if not ok then
    os.remove(tmp)
    return nil, err
  end
  return path
end

--- Read a plain Lua data file without executing code (the settings rules).
-- Returns a table or nil; a missing or hostile file is simply nil.
function M.read_data(path)
  local value = load_chunk(path)
  if type(value) ~= "table" then return nil end
  return value
end

return M
