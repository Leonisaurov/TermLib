-- luamake: built-in project templates for `luamake init`.
-- The default is a compact, testable multi-file Lua project. LOVE Native
-- keeps its own template in luamake/love.lua (it needs the SDK manifest).

local util = require("luamake.util")

local M = {}

M.NAMES = { "lua", "love-native" }

local function validate_name(name)
  name = tostring(name or "")
  if not name:match("^[%w_%-%.]+$") then
    error("init: invalid project name '" .. name .. "' ([A-Za-z0-9_-.])", 0)
  end
  return name
end

local function lua_template(name)
  local module = name:gsub("[^%w_]", "_")
  return {
    ["xmake.lua"] = string.format([[
set_project("%s")
set_version("0.1.0")
add_includedirs("src")

target("%s")
    set_kind("binary")
    add_files("main.lua", "src/%s.lua")

target("tests")
    set_kind("test")
    add_files("tests/run.lua")
]], name, name, module),
    ["main.lua"] = string.format([[
local %s = require("%s")

print(%s.greet("TermLib"))
]], module, module, module),
    ["src/" .. module .. ".lua"] = [[
local M = {}

function M.greet(name)
  return "Hello, " .. tostring(name) .. "!"
end

return M
]],
    ["tests/run.lua"] = string.format([[
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local %s = require("%s")
assert(%s.greet("world") == "Hello, world!")
print("tests ok")
]], module, module, module),
    ["README.md"] = string.format([[
# %s

A Lua project managed by LuaMake.

```sh
luamake build
luamake run
luamake test
luamake package
```

`luamake init` created `xmake.lua`, `main.lua`, `src/%s.lua` and `tests/run.lua`.
]], name, module),
  }
end

--- Create a project from a template. Returns the sorted file list.
function M.create(dir, opts)
  opts = opts or {}
  local template = opts.template or "lua"
  if template ~= "lua" then
    error("unknown init template '" .. tostring(template) .. "' (available: lua, love-native)", 0)
  end
  if util.exists(dir) and #util.list_files(dir) > 0 then
    error("init: " .. tostring(dir) .. " is not empty (create a project in an empty directory)", 0)
  end
  local name = validate_name(opts.name or util.basename(util.absolute(dir)))
  local files = {}
  for rel, content in pairs(lua_template(name)) do
    util.write_file(util.join(dir, rel), (content:gsub("@NAME@", name)))
    files[#files + 1] = rel
  end
  table.sort(files)
  return files
end

M.validate_name = validate_name

return M
