-- Studio: Lua syntax highlighting for the TermLib editor.
-- Returns byte-offset spans { start, stop, style } for one line.

local M = {}

local KEYWORDS = {}
for word in ([[and break do else elseif end false for function goto if in
               local nil not or repeat return then true until while]]):gmatch("%S+") do
  KEYWORDS[word] = true
end

function M.lua(line)
  local spans = {}
  local n = #line
  local i = 1
  while i <= n do
    local rest = line:sub(i)
    if rest:sub(1, 2) == "--" then
      spans[#spans + 1] = { start = i, stop = n, style = "bright_black" }
      break
    end
    local c = rest:sub(1, 1)
    if c == '"' or c == "'" then
      local j = i + 1
      while j <= n do
        local d = line:sub(j, j)
        if d == "\\" then
          j = j + 2
        elseif d == c then
          j = j + 1
          break
        else
          j = j + 1
        end
      end
      local stop = math.min(n, j - 1)
      spans[#spans + 1] = { start = i, stop = stop, style = "yellow" }
      i = stop + 1
    elseif c == "[" and rest:match("^%[=*%[") then
      local eq = rest:match("^%[(=*)%[") or ""
      local closer = "]" .. eq .. "]"
      local _, e = line:find(closer, i + #eq + 2, true)
      if e then
        spans[#spans + 1] = { start = i, stop = e, style = "yellow" }
        i = e + 1
      else
        spans[#spans + 1] = { start = i, stop = n, style = "yellow" }
        break
      end
    else
      local word = rest:match("^[%a_][%w_]*")
      if word then
        if KEYWORDS[word] then
          spans[#spans + 1] = { start = i, stop = i + #word - 1, style = "bold cyan" }
        elseif line:sub(i + #word, i + #word) == "(" then
          spans[#spans + 1] = { start = i, stop = i + #word - 1, style = "green" }
        end
        i = i + #word
      else
        local number = rest:match("^%d[%w%.]*")
        if number then
          spans[#spans + 1] = { start = i, stop = i + #number - 1, style = "magenta" }
          i = i + #number
        else
          i = i + 1
        end
      end
    end
  end
  return spans
end

return M
