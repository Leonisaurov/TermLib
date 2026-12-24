-- Structured diagnostics for the LuaNC pipeline.
--
-- A diagnostic is a plain table with a metatable that renders it as
--   file.lua:12:5: syntax error: unexpected symbol near '$'
-- Raising it with error(d, 0) preserves the table for programmatic
-- consumers (Studio can inspect .line, .col, .stage) while tostring()
-- gives the human message.

local M = {}

-- Message style.  "detailed" (default) is the compiler's own format,
-- file:line:col: stage: message.  "reference" renders file:line: message,
-- the format Lua 5.4 returns from load() for syntax and semantic errors;
-- the Native Dynamic loader selects it so programs see reference messages.
M.style = "detailed"

function M.set_style(style)
  M.style = style or "detailed"
end

-- How the reference shows a chunk name (luaO_chunkid): '=name' is the name
-- itself, '@file' the file path (tail-truncated when long) and anything
-- else is a string chunk: [string "..."].
local IDSIZE = 60
local function chunkid(source)
  source = source or "?"
  local first = source:sub(1, 1)
  if first == "=" then
    local name = source:sub(2)
    if #name <= IDSIZE - 1 then return name end
    return name:sub(1, IDSIZE - 1)
  end
  if first == "@" then
    local name = source:sub(2)
    if #name <= IDSIZE - 1 then return name end
    return "..." .. name:sub(-(IDSIZE - 4))
  end
  -- A string chunk: the first line, truncated to leave room for the
  -- [string "..."] wrapper; a newline always shows as "...".
  local nl = source:find("\n", 1, true)
  local text = nl and source:sub(1, nl - 1) or source
  local room = IDSIZE - 15        -- prefix 9 + "..." 3 + suffix 2 + NUL 1
  if nl or #text >= room then
    if #text > room then text = text:sub(1, room) end
    return '[string "' .. text .. '..."]'
  end
  return '[string "' .. text .. '"]'
end

local mt = {
  __tostring = function(d)
    local where = chunkid(d.file)
    if d.line then
      where = where .. ":" .. tostring(d.line)
      if d.col and M.style ~= "reference" then where = where .. ":" .. tostring(d.col) end
    end
    if M.style == "reference" then
      return where .. ": " .. d.message
    end
    return where .. ": " .. (d.stage or "error") .. ": " .. d.message
  end,
}

M.chunkid = chunkid

function M.new(stage, file, line, col, message)
  return setmetatable({
    stage = stage, file = file, line = line, col = col, message = message,
  }, mt)
end

function M.raise(stage, file, line, col, message)
  error(M.new(stage, file, line, col, message), 0)
end

function M.is(value)
  return type(value) == "table" and getmetatable(value) == mt
end

-- Render any thrown value (diagnostic table or plain string) as text.
function M.render(value)
  if M.is(value) then return tostring(value) end
  return tostring(value)
end

return M
