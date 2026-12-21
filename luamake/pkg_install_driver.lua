-- luamake: package install driver.
--
-- Runs a package definition's on_install() in a separate Lua process whose
-- working directory is the extracted source tree. Inputs come from the
-- environment (set by luamake/package.lua):
--   LUAMAKE_PKG_ROOT     repository root (package.path)
--   LUAMAKE_PKG_DEF      package definition file
--   LUAMAKE_PKG_PREFIX   install prefix (package:installdir())
--   LUAMAKE_PKG_VERSION  resolved version
--   LUAMAKE_PKG_CONFIGS  Lua file returning the configuration table
--   LUAMAKE_PKG_DEPS     Lua file returning the dependency manifests
--   LUAMAKE_PKG_RESULT   where to write { engines = {...} }
--   LUAMAKE_PKG_MODE     debug/release

local root = os.getenv("LUAMAKE_PKG_ROOT") or "."
local driver_dir = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local install_root = driver_dir .. "/.."
package.path = install_root .. "/?.lua;" .. install_root .. "/?/init.lua;"
  .. root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local pkgdef = require("luamake.pkgdef")

local def
local def_path = os.getenv("LUAMAKE_PKG_DEF")
if def_path and def_path ~= "" then
  def = pkgdef.load(def_path)
else
  -- Inline definition: re-evaluate the project script in this process and
  -- take the definition it registers. The driver's cwd is the extracted
  -- source tree, so relative commands run there.
  local Project = require("luamake.project")
  local project = Project.new(root, "xmake.lua", {
    mode = os.getenv("LUAMAKE_PKG_MODE") or "release",
  }):load()
  local name = assert(os.getenv("LUAMAKE_PKG_NAME"), "LUAMAKE_PKG_NAME is not set")
  def = project.package_defs[name]
  if not def then error("package definition not found: " .. name) end
end
local prefix = assert(os.getenv("LUAMAKE_PKG_PREFIX"), "LUAMAKE_PKG_PREFIX is not set")
local version = os.getenv("LUAMAKE_PKG_VERSION") or "0.0.0"

local configs = {}
local configs_path = os.getenv("LUAMAKE_PKG_CONFIGS")
if configs_path then
  -- Written by luamake itself as a serialized table: data, never a script.
  local text = require("luamake.util").read_file(configs_path)
  configs = require("luamake.evaluator").load_data(text, "@configs") or {}
end

local deps = {}
local deps_path = os.getenv("LUAMAKE_PKG_DEPS")
if deps_path then
  local text = require("luamake.util").read_file(deps_path)
  deps = require("luamake.evaluator").load_data(text, "@deps") or {}
  -- package:dep(name) returns a package-like object; fetch() gives its
  -- install manifest (includedirs, linkdirs, links, ...), as in Xmake.
  for _, dep in pairs(deps) do
    if type(dep) == "table" and dep.fetch == nil then
      dep.fetch = function(self) return self end
    end
  end
end

local pkg = pkgdef.new_package(def, prefix, version, configs, {
  mode = os.getenv("LUAMAKE_PKG_MODE") or "release",
  srcdir = ".",
  deps = deps,
})

-- on_load runs before on_install, as in Xmake: it may add deps or links.
if def.hooks.load then
  local okload, loaderr = pcall(def.hooks.load, pkg)
  if not okload then io.stderr:write("on_load failed: ", tostring(loaderr), "\n") end
end

local fn = def.hooks.install
if not fn then
  io.stderr:write("package " .. tostring(def.name) .. " has no on_install\n")
  os.exit(1)
end

-- Apply the version-matching patches before the recipe runs, like Xmake.
do
  local semver = require("luamake.semver")
  local sha256 = require("luamake.sha256")
  local util = require("luamake.util")
  for _, patch in ipairs(def.patches or {}) do
    local applies = true
    if patch.version and patch.version ~= "" then
      local ok, matched = pcall(semver.satisfies, version, patch.version)
      applies = ok and matched or false
    end
    if applies then
      local file = patch.file
      if not util.is_absolute(file) then file = def.scriptdir .. "/" .. file end
      local data = util.read_file(file)
      if not data then
        io.stderr:write("patch not found: ", tostring(file), "\n")
        os.exit(1)
      end
      if patch.sha256 and sha256.sha256(data) ~= patch.sha256 then
        io.stderr:write("patch checksum mismatch: ", tostring(file), "\n")
        os.exit(1)
      end
      local okpatch, code = os.execute("patch -p1 -i " .. util.shell_quote(file))
      if not (okpatch == true or okpatch == 0) then
        io.stderr:write("patch failed (", tostring(code), "): ", tostring(file), "\n")
        os.exit(1)
      end
    end
  end
end

local ok, err = pcall(fn, pkg)
if not ok then
  io.stderr:write("on_install failed: ", tostring(err), "\n")
  os.exit(1)
end

local result_path = os.getenv("LUAMAKE_PKG_RESULT")
if result_path then
  local engines = pkg:engines()
  local quoted = {}
  for index, name in ipairs(engines) do quoted[index] = string.format("%q", name) end
  local f = assert(io.open(result_path, "w"))
  f:write("return { engines = { ", table.concat(quoted, ", "), " } }\n")
  f:close()
end
