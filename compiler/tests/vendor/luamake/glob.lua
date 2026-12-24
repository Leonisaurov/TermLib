-- luamake: glob matching ("*.lua", "src/**.lua", "src/*/?.lua", "[ab].lua").

local M = {}

local function escape(c)
  return c:gsub("(%W)", "%%%1")
end

--- Convert a glob to an anchored Lua pattern.
function M.to_pattern(glob)
  glob = tostring(glob)
  if package.config:sub(1, 1) == "\\" then glob = glob:gsub("\\", "/") end
  local out = { "^" }
  local i = 1
  while i <= #glob do
    local c = glob:sub(i, i)
    if c == "*" then
      if glob:sub(i + 1, i + 1) == "*" then
        out[#out + 1] = ".*"
        i = i + 1
      else
        out[#out + 1] = "[^/]*"
      end
    elseif c == "?" then
      out[#out + 1] = "[^/]"
    elseif c == "[" then
      local j = glob:find("]", i + 1, true)
      if j then
        local class = glob:sub(i, j):gsub("^%[!", "[^")
        out[#out + 1] = class
        i = j
      else
        out[#out + 1] = "%["
      end
    else
      out[#out + 1] = escape(c)
    end
    i = i + 1
  end
  out[#out + 1] = "$"
  return table.concat(out)
end

function M.match(glob, path)
  path = tostring(path):gsub("\\", "/")
  return path:match(M.to_pattern(glob)) ~= nil
end

local file_cache = {}

--- Directory that must contain every match of a pattern: the literal text
-- before the first wildcard, up to its last slash. "src/**.c" only needs
-- "src"; "*.c" needs the whole root. Limiting the walk keeps a large build
-- directory out of the listing (the whole-tree scan was seconds per load).
local function search_prefix(pattern)
  local first = pattern:find("[*?[]")
  if not first then return "" end
  local head = pattern:sub(1, first - 1)
  return head:match("^(.*)/") or ""
end

local function all_files(root, prefix)
  local key = (root or ".") .. "\0" .. (prefix or "")
  if file_cache[key] then return file_cache[key] end
  local util = require("luamake.util")
  local base = root or "."
  local walk = (prefix and prefix ~= "") and util.join(base, prefix) or base
  local files = {}
  for _, f in ipairs(util.list_files(walk)) do
    files[#files + 1] = util.relative(base, f)
  end
  table.sort(files)
  file_cache[key] = files
  return files
end

--- Expand a pattern relative to root. Returns paths relative to root, sorted.
function M.expand(root, pattern)
  local util = require("luamake.util")
  pattern = tostring(pattern):gsub("\\", "/")
  local base = root or "."

  if not pattern:find("[*?[]") then
    if util.exists(util.join(base, pattern)) then return { util.normalize(pattern) } end
    return {}
  end

  local files = all_files(base, search_prefix(pattern))
  local matches = {}
  for _, f in ipairs(files) do
    if M.match(pattern, f) then matches[#matches + 1] = f end
  end
  return matches
end

--- Forget the cached file listing (after creating/removing files).
function M.invalidate()
  file_cache = {}
end

return M
