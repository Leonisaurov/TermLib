-- Generate a LuaRocks rockspec for TermLib from the source tree.
-- Usage: lua tools/gen_rockspec.lua [version]
-- The rockspec is a distribution artifact; nothing is published.

local version = arg[1] or "0.4.0"
local script = arg[0] or ""
local root = script:match("^(.*)[/\\]tools[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/?.lua;" .. root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local util = require("luamake.util")

local modules = {}
for _, file in ipairs(util.list_files(root .. "/src/termlib")) do
  local rel = util.relative(root .. "/src", file)
  local module = rel:gsub("%.lua$", ""):gsub("/", "."):gsub("%.init$", "")
  modules[module] = file
end

local names = {}
for name in pairs(modules) do names[#names + 1] = name end
table.sort(names)

local lines = {
  'package = "termlib"',
  string.format('version = "%s-1"', version),
  "",
  "-- local build only: luarocks make ignores the source for a rockspec in",
  "-- the current directory",
  'source = { url = "file://." }',
  'description = {',
  '  summary = "Pure-Lua terminal UI framework",',
  '  detailed = "Widgets, diff renderer, Unicode 15.1 grapheme handling, layers, reactive state and POSIX/headless backends - no C modules.",',
  '  license = "MIT",',
  '}',
  'dependencies = { "lua >= 5.1" }',
  'build = {',
  '  type = "builtin",',
  '  modules = {',
}
for _, name in ipairs(names) do
  lines[#lines + 1] = string.format('    [%q] = %q,', name, modules[name])
end
lines[#lines + 1] = "  },"
lines[#lines + 1] = "}"

local out = root .. "/termlib-" .. version .. "-1.rockspec"
util.write_file(out, table.concat(lines, "\n") .. "\n")
print("wrote " .. out .. " (" .. #names .. " modules)")
