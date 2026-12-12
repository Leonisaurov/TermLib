-- TermLib: small OS helpers.
-- Pure Lua cannot list directories or pass arbitrary arguments to processes,
-- so a few documented shell utilities are used when unavoidable.

local M = {}

--- Quote a string for the POSIX shell.
function M.shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

--- Run a command and capture stdout (nil when popen fails).
function M.exec_capture(cmd)
  local p = io.popen(cmd)
  if not p then return nil end
  local out = p:read("*a")
  p:close()
  return out
end

--- Join path segments with "/" and collapse repeated separators.
function M.join(...)
  local parts = {}
  for _, part in ipairs({ ... }) do
    if part and part ~= "" then parts[#parts + 1] = tostring(part) end
  end
  local path = table.concat(parts, "/")
  path = path:gsub("//+", "/")
  if #path > 1 then path = path:gsub("/$", "") end
  return path
end

function M.dirname(path)
  path = tostring(path)
  if package.config:sub(1, 1) == "\\" then path = path:gsub("\\", "/") end
  local dir = path:match("^(.*)/[^/]+$")
  if not dir or dir == "" then return "." end
  return dir
end

function M.basename(path)
  return tostring(path):match("([^/\\]+)$") or path
end

function M.exists(path)
  local f = io.open(path, "rb")
  if f then f:close(); return true end
  return false
end

return M
