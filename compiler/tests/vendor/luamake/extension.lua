-- luamake: extension manifests.
--
-- External extensions (a directory included from xmake.lua) can declare
-- themselves so dependencies, versions and provided names are checked:
--
--   local ext = require("luamake.extension")
--   ext.declare{
--     name = "acme.rust",
--     version = "1.0.0",
--     requires = { "luamake>=0.3" },
--     provides = { rules = { "rust.staticlib" }, modules = { "acme.tools" } },
--   }
--
-- Declarations are collected while the project loads and validated at the
-- end of Project:load(): duplicate extension names, duplicate providers,
-- missing or incompatible requirements and dependency cycles are reported
-- with the extension names involved. A project without extensions pays
-- nothing beyond one empty registry.
--
-- This is metadata and diagnostics, not a sandbox: an extension is trusted
-- Lua (see docs/extensions.md).

local M = {}

local function fail(message) error("luamake.extension: " .. message, 0) end

local function parse_version(value)
  local major, minor, patch = tostring(value):match("^(%d+)%.(%d+)%.(%d+)")
  if not major then return nil end
  return { tonumber(major), tonumber(minor), tonumber(patch) }
end

local function compare(a, b)
  for i = 1, 3 do
    if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end
  end
  return 0
end

local function satisfies(version, op, wanted)
  if not op then return true end
  local have, want = parse_version(version), parse_version(wanted)
  if not have or not want then return false end
  local order = compare(have, want)
  if op == ">=" then return order >= 0 end
  if op == ">" then return order > 0 end
  if op == "<=" then return order <= 0 end
  if op == "<" then return order < 0 end
  if op == "=" then return order == 0 end
  if op == "~" then return have[1] == want[1] and have[2] == want[2] and order >= 0 end
  if op == "^" then return have[1] == want[1] and order >= 0 end
  return false
end

local Registry = {}
Registry.__index = Registry

-- A stack: a project load can nest (a package recipe that loads a subproject),
-- and each load validates its own declarations.
local active = {}

function M.begin(project)
  local registry = setmetatable({ project = project, entries = {}, order = {} }, Registry)
  active[#active + 1] = registry
  return registry
end

--- Declare an extension from a script evaluated during the project load.
function M.declare(descriptor)
  local registry = active[#active]
  if not registry then
    fail("declare() must run while a project loads (call it from an included script)")
  end
  return registry:declare(descriptor)
end

--- Validate the declarations collected for the project being loaded and
-- attach them as project.extensions. Called by Project:load().
function M.finish()
  local registry = table.remove(active)
  if not registry then return nil end
  registry:check()
  registry.project.extensions = registry
  return registry
end

function Registry:declare(descriptor)
  if type(descriptor) ~= "table" then fail("an extension manifest must be a table") end
  local name = descriptor.name
  if type(name) ~= "string" or name == "" then fail("an extension needs a non-empty name") end
  if not parse_version(descriptor.version) then
    fail("extension '" .. name .. "' needs a MAJOR.MINOR.PATCH version")
  end
  if self.entries[name] then fail("duplicate extension '" .. name .. "'") end
  local requires = {}
  for _, text in ipairs(descriptor.requires or {}) do
    local dep, op, version = tostring(text):match("^([%w_.%-]+)%s*([<>=~^]*)%s*(.-)$")
    if not dep then fail("malformed requirement '" .. tostring(text) .. "' in '" .. name .. "'") end
    if op ~= "" then
      local major, minor, patch = version:match("^(%d+)%.?(%d*)%.?(%d*)")
      if not major then fail("requirement '" .. text .. "' has no valid version") end
      version = string.format("%s.%s.%s", major, minor ~= "" and minor or "0",
        patch ~= "" and patch or "0")
    else
      version = nil
    end
    requires[#requires + 1] = { text = text, name = dep, op = op ~= "" and op or nil, version = version }
  end
  local entry = {
    name = name,
    version = descriptor.version,
    requires = requires,
    provides = descriptor.provides or {},
    description = descriptor.description,
    homepage = descriptor.homepage,
    script = self.project._script_dir,
  }
  self.entries[name] = entry
  self.order[#self.order + 1] = name
  return entry
end

function Registry:get(name) return self.entries[name] end

function Registry:list()
  local out = {}
  for index, name in ipairs(self.order) do out[index] = self.entries[name] end
  return out
end

--- Every provided name with the extension that provides it (duplicates are
-- an error: two extensions cannot own the same rule/module/task).
function Registry:providers()
  local seen = {}
  for _, entry in ipairs(self:list()) do
    for kind, names in pairs(entry.provides) do
      if type(names) == "string" then names = { names } end
      for _, provided in ipairs(names) do
        local key = kind .. ":" .. tostring(provided)
        if seen[key] then
          fail("'" .. key .. "' is provided by both '" .. seen[key] .. "' and '" .. entry.name .. "'")
        end
        seen[key] = entry.name
      end
    end
  end
  return seen
end

function Registry:check()
  local luamake_version = require("luamake.init").version
  for _, entry in ipairs(self:list()) do
    for _, requirement in ipairs(entry.requires) do
      if requirement.name == "luamake" then
        if not satisfies(luamake_version, requirement.op, requirement.version) then
          fail("'" .. requirement.text .. "' required by '" .. entry.name
            .. "' is not satisfied by luamake " .. luamake_version)
        end
      else
        local dep = self.entries[requirement.name]
        if not dep then
          fail("'" .. entry.name .. "' requires missing extension '" .. requirement.name .. "'")
        end
        if not satisfies(dep.version, requirement.op, requirement.version) then
          fail("'" .. entry.name .. "' requires '" .. requirement.text
            .. "' but '" .. dep.name .. "' is " .. dep.version)
        end
      end
    end
  end
  self:providers()
  -- dependency cycles
  local state = {}
  local function visit(name, chain)
    if state[name] == "done" then return end
    if state[name] == "visiting" then
      local names = { name }
      for index = #chain, 1, -1 do
        table.insert(names, 1, chain[index])
        if chain[index] == name then break end
      end
      fail("extension dependency cycle: " .. table.concat(names, " -> "))
    end
    state[name] = "visiting"
    chain[#chain + 1] = name
    for _, requirement in ipairs(self.entries[name].requires) do
      if self.entries[requirement.name] then visit(requirement.name, chain) end
    end
    chain[#chain] = nil
    state[name] = "done"
  end
  for _, name in ipairs(self.order) do visit(name, {}) end
end

M.Registry = Registry

return M
