-- Author tool: validate every package manifest of a repository tree.
--
-- usage: lua examples/repository/tools/validate.lua [packages-dir]
--
-- Checks that each packages/<name>/<version>/ has a loadable luamake.pkg whose
-- name and version match the directory, a semantic version, a description,
-- existing includedirs and parseable dependencies. Exits 1 on any error; a
-- clean tree prints "valid: N package(s)".

local script = arg and arg[0] or ""
local repo = script:match("^(.*)[/\\]tools[/\\][^/\\]*$") or "."
local root = repo .. "/../.."
package.path = root .. "/?.lua;" .. root .. "/src/?.lua;"
  .. root .. "/src/?/init.lua;" .. package.path

local util = require("luamake.util")
local semver = require("luamake.semver")
local pkgmod = require("luamake.package")

local function subdirs(path)
  local out = util.exec_capture(
    "find " .. util.shell_quote(path) .. " -mindepth 1 -maxdepth 1 -type d -printf '%f\\n' 2>/dev/null | sort")
  local list = {}
  for line in (out or ""):gmatch("[^\n]+") do list[#list + 1] = line end
  return list
end

local function load_manifest(path)
  local chunk, err
  if setfenv then
    chunk, err = loadfile(path)
    if chunk then setfenv(chunk, {}) end
  else
    chunk, err = loadfile(path, "t", {})
  end
  if not chunk then return nil, err end
  local ok, value = pcall(chunk)
  if not ok then return nil, value end
  if type(value) ~= "table" then return nil, "manifest does not return a table" end
  return value
end

local dir = arg[1] or (repo .. "/packages")
local errors, checked = {}, 0
local seen = {}
for _, name in ipairs(subdirs(dir)) do
  local versions = subdirs(util.join(dir, name))
  if #versions == 0 then errors[#errors + 1] = name .. ": no versions" end
  for _, version in ipairs(versions) do
    local path = util.join(dir, name, version)
    local key = name .. "@" .. version
    if seen[key] then errors[#errors + 1] = key .. ": duplicate package" end
    seen[key] = true
    local manifest, err = load_manifest(util.join(path, "luamake.pkg"))
    if not manifest then
      errors[#errors + 1] = key .. ": " .. tostring(err)
    else
      checked = checked + 1
      if manifest.name ~= name then
        errors[#errors + 1] = key .. ": manifest name is " .. tostring(manifest.name)
      end
      if manifest.version ~= version then
        errors[#errors + 1] = key .. ": manifest version is " .. tostring(manifest.version)
      end
      if not semver.valid(version) then
        errors[#errors + 1] = key .. ": not a semantic version"
      end
      if type(manifest.description) ~= "string" or manifest.description == "" then
        errors[#errors + 1] = key .. ": missing description"
      end
      for _, include in ipairs(manifest.includedirs or {}) do
        if not util.is_dir(util.join(path, include)) then
          errors[#errors + 1] = key .. ": includedir '" .. include .. "' does not exist"
        end
      end
      for _, dep in ipairs(manifest.deps or {}) do
        local dep_name = pkgmod.parse_requirement(dep)
        if not dep_name then errors[#errors + 1] = key .. ": invalid dependency '" .. tostring(dep) .. "'" end
        if dep_name == name then errors[#errors + 1] = key .. ": depends on itself" end
      end
    end
  end
end

for _, message in ipairs(errors) do print("error: " .. message) end
if #errors > 0 then
  print(string.format("%d error(s) in %d package(s)", #errors, checked))
  os.exit(1)
end
print(string.format("valid: %d package(s) in %s", checked, dir))
