-- Shared native compilation of the six TermLib applications.
--
--   local apps = require("native_apps")
--   local path = apps.compile(root, outdir, apps.APPS[1])
--
-- Used by tools/g10_native_apps.lua (PTY smoke) and by the native
-- distribution (tools/dist.lua), so both build exactly the same binaries from
-- the same generated manifests.

local M = {}

M.APPS = {
  { name = "notes", main = "apps/notes/main.lua", roots = { ".", "src", "apps/notes" }, app_root = "apps/notes" },
  { name = "dbexplorer", main = "apps/dbexplorer/main.lua", roots = { ".", "src", "apps/dbexplorer" }, app_root = "apps/dbexplorer" },
  { name = "logviewer", main = "apps/logviewer/main.lua", roots = { ".", "src", "apps/logviewer" }, app_root = "apps/logviewer" },
  { name = "files", main = "examples/filemanager.lua", roots = { ".", "src", "examples" } },
  { name = "monitor", main = "examples/dashboard.lua", roots = { ".", "src", "examples" } },
  { name = "studio", main = "studio/main.lua", roots = { ".", "src" } },
}

-- Loads the LuaNC frontend/backend from this checkout. Not named `load`:
-- that would shadow the global host loader the manifest needs.
local function load_compiler(root)
  package.path = root .. "/compiler/src/?.lua;" .. root .. "/compiler/src/?/init.lua;"
    .. root .. "/?.lua;" .. package.path
  local driver = require("luanc.driver")
  local backend = require("luanc.backend.c")
  require("luanc.backend.c.emit").runtime_dir = root .. "/compiler/src/luanc/backend/c/runtime"
  return driver, backend
end

-- Extra modules compiled in so dynamic requires resolve. Only modules that a
-- program may require by name at run time belong here; statically reachable
-- ones are found by the manifest itself.
local function module_list(root, app, util)
  local names, seen = {}, {}
  local function add(name, file)
    if name ~= "" and not seen[name] and file ~= app.main then
      seen[name] = true; names[#names + 1] = name
    end
  end
  local function add_tree(dir, base)
    local full = root .. "/" .. dir
    if not util.is_dir(full) then return end
    for _, file in ipairs(util.list_files(full)) do
      local sub = util.relative(full, file)
      if sub:match("%.lua$") then
        local name = sub:gsub("%.lua$", ""):gsub("/", "."):gsub("%.init$", "")
        add(base and (base .. "." .. name) or name, util.relative(root, file))
      end
    end
  end
  -- TermLib's own dynamic requires (widgets by name).
  add_tree("src")
  if app.name == "studio" then add_tree("studio", "studio") end
  if app.app_root then add_tree(app.app_root) end
  table.sort(names)
  return names
end

--- Writes the generated manifest for one application and returns its path.
function M.write_manifest(root, outdir, app)
  local util = require("luamake.util")
  local modules = module_list(root, app, util)
  local path = outdir .. "/" .. app.name .. ".luanc.lua"
  -- Absolute: a relative outdir would make every manifest path a chain of
  -- ".." against an absolute source tree.
  local dir = util.absolute(util.dirname(path))
  local function rel(p) return util.relative(dir, util.absolute(root .. "/" .. p)) end
  local lines = {
    "return {",
    string.format("  name = %q,", app.name),
    string.format("  main = %q,", rel(app.main)),
    string.format("  root = %q,", rel(".")),
    "  roots = {",
  }
  for _, r in ipairs(app.roots) do lines[#lines + 1] = string.format("    %q,", rel(r)) end
  lines[#lines + 1] = "  },"
  lines[#lines + 1] = "  modules = {"
  for _, m in ipairs(modules) do lines[#lines + 1] = string.format("    %q,", m) end
  lines[#lines + 1] = "  },"
  lines[#lines + 1] = string.format("  output = %q,", outdir .. "/" .. app.name)
  lines[#lines + 1] = "  optimize = 1,"
  lines[#lines + 1] = "}"
  util.write_file(path, table.concat(lines, "\n") .. "\n")
  return path
end

--- Compiles one application. Returns the executable path or nil, stage/error.
function M.compile(root, outdir, app)
  local util = require("luamake.util")
  util.mkdir_p(outdir)
  local driver, backend = load_compiler(root)
  local manifest = M.write_manifest(root, outdir, app)
  local ok, result = pcall(driver.compile_manifest, manifest, {
    loader = loadstring or load, optimize = 1, mode = "strict",
    backend = function(lowered, o) return backend.compile(lowered, o) end,
  })
  if not ok or result.stage ~= "exe" then
    return nil, tostring(ok and result.stage or result):gsub("\n.*$", "")
  end
  return result.path
end

return M
