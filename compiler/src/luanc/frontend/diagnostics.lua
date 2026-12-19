-- Structured diagnostics for the LuaNC pipeline.
--
-- A diagnostic is a plain table with a metatable that renders it as
--   file.lua:12:5: syntax error: unexpected symbol near '$'
-- Raising it with error(d, 0) preserves the table for programmatic
-- consumers (Studio can inspect .line, .col, .stage) while tostring()
-- gives the human message.

local M = {}

local mt = {
  __tostring = function(d)
    local where = d.file or "?"
    if d.line then
      where = where .. ":" .. tostring(d.line)
      if d.col then where = where .. ":" .. tostring(d.col) end
    end
    return where .. ": " .. (d.stage or "error") .. ": " .. d.message
  end,
}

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
