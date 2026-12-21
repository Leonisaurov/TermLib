-- TermLib Studio entry point.
-- Run from the repository root (lua studio/main.lua) or through the luamake
-- launcher (build/bin/studio); the project root is found by walking up to the
-- nearest xmake.lua.

local function find_root(start)
  local dir = start
  for _ = 1, 8 do
    local f = io.open(dir .. "/xmake.lua", "r")
    if f then
      f:close()
      return dir
    end
    dir = dir .. "/.."
  end
  return nil
end

-- Collapse "." and ".." components (e.g. "build/bin/../.." -> ".").
local function normalize(path)
  local absolute = path:sub(1, 1) == "/"
  local parts = {}
  for part in path:gmatch("[^/]+") do
    if part == ".." then
      if #parts > 0 and parts[#parts] ~= ".." then
        table.remove(parts)
      elseif not absolute then
        parts[#parts + 1] = ".."
      end
    elseif part ~= "." then
      parts[#parts + 1] = part
    end
  end
  local out = table.concat(parts, "/")
  if absolute then return "/" .. out end
  return out == "" and "." or out
end

local here = (arg and arg[0]) or "."
local start = here:match("^(.*)[/\\][^/\\]*$") or "."
local root = normalize(find_root(start) or find_root(".") or ".")

package.path = root .. "/?.lua;"
  .. root .. "/?/init.lua;"
  .. root .. "/src/?.lua;"
  .. root .. "/src/?/init.lua;"
  .. (package.path or "")

-- Optional project directory: `lua studio/main.lua [project]` (or
-- STUDIO_PROJECT). The repository root stays the source of the luamake
-- launcher; the project is what the explorer, builds and Git commands use.
local project = os.getenv("STUDIO_PROJECT") or (arg and arg[1])
if project and project ~= "" then project = normalize(project) end

require("studio.app").run(root, project)
