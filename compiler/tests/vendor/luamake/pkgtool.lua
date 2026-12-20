-- luamake: package authoring (the developer side of the package manager).
--
-- These helpers work on a package directory, not on a build project: there
-- may be no xmake.lua yet. They only write new files or edit the manifest's
-- version line; every generated file is valid Lua that the package manager
-- can consume as-is.

local util = require("luamake.util")
local semver = require("luamake.semver")

local M = {}

local TEMPLATE_MANIFEST = [[
-- Package manifest read by the luamake package manager.
return {
  name = %q,
  version = %q,
  description = %q,
  includedirs = { "src" },
}
]]

local TEMPLATE_SOURCE = [[
-- %s: package entry module.
local M = {}

M.version = %q

function M.greeting()
  return "hello from %s"
end

return M
]]

local TEMPLATE_README = [[
# %s

A luamake package.

- Manifest: `luamake.pkg` (name, version, description, includedirs).
- Sources: `src/` (`src/init.lua` is the entry module).

Consume it from a project's `xmake.lua`:

```lua
add_repositories("<path or URL of the repository that carries this package>")
add_requires("%s %s")
```

Bump the version with `luamake pkg bump . patch|minor|major`.
]]

--- Create a package skeleton in `dir`. opts: name, version.
-- Returns { name, version, files } or nil, error. Never overwrites.
function M.init(dir, opts)
  opts = opts or {}
  dir = dir or "."
  local name = opts.name
  if not name or name == "" then
    name = util.basename(util.absolute(dir))
  end
  if not name:match("^[%w][%w%._%-]*$") then
    return nil, "invalid package name '" .. tostring(name) .. "'"
  end
  local version = opts.version or "0.1.0"
  if not semver.valid(version) then
    return nil, "invalid version '" .. tostring(version) .. "'"
  end
  local manifest = util.join(dir, "luamake.pkg")
  if util.exists(manifest) then
    return nil, manifest .. " already exists"
  end
  util.mkdir_p(util.join(dir, "src"))
  local files = {
    { "luamake.pkg", TEMPLATE_MANIFEST:format(name, version, name .. " package") },
    { "src/init.lua", TEMPLATE_SOURCE:format(name, version, name) },
    { "README.md", TEMPLATE_README:format(name, name, version) },
  }
  for _, item in ipairs(files) do
    util.write_file(util.join(dir, item[1]), item[2])
  end
  return { name = name, version = version, dir = dir }
end

--- The next version for a bump part (major, minor, patch), prerelease dropped.
function M.next_version(version, part)
  local parsed = semver.parse(version)
  if not parsed then return nil, "invalid version '" .. tostring(version) .. "'" end
  if part == "major" then
    parsed.major = parsed.major + 1
    parsed.minor, parsed.patch = 0, 0
  elseif part == "minor" then
    parsed.minor = parsed.minor + 1
    parsed.patch = 0
  elseif part == "patch" then
    parsed.patch = parsed.patch + 1
  else
    return nil, "unknown part '" .. tostring(part) .. "' (major, minor, patch)"
  end
  return parsed.major .. "." .. parsed.minor .. "." .. parsed.patch
end

--- Rewrite the version line of a manifest in place (comments preserved).
-- Returns the new version or nil, error. The file is written atomically.
function M.bump(manifest_path, part)
  local content = util.read_file(manifest_path)
  if not content then return nil, "cannot read " .. tostring(manifest_path) end
  local current = content:match("version%s*=%s*[\"']([^\"']+)[\"']")
  if not current then return nil, "no version field in " .. manifest_path end
  local next_version, err = M.next_version(current, part)
  if not next_version then return nil, err end
  local replaced
  local updated
  updated, replaced = content:gsub("(version%s*=%s*[\"'])[^\"']+([\"'])", "%1" .. next_version .. "%2", 1)
  if replaced == 0 then return nil, "no version field in " .. manifest_path end
  util.write_file_atomic(manifest_path, updated)
  return next_version
end

return M
