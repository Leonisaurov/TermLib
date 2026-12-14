-- TermLib: extension registry with dependencies, versions and lifecycle.
--
-- An extension is an ordinary Lua module installed on package.path (a rock or
-- a plain directory) that returns a descriptor:
--
--   return {
--     name = "acme.solarized",
--     version = "1.0.0",
--     kind = "theme",                       -- widget|theme|command|service|plugin|adapter
--     requires = { "termlib>=0.3", "acme.core~1.2" },
--     setup = function(ctx) ... return handle end,
--     teardown = function(ctx, handle) ... end,
--     value = theme_table,
--   }
--
-- The registry never reaches into private modules: an extension is required
-- by module name exactly like any installed rock. The product itself is a
-- virtual entry: a requirement on "termlib" is checked against the running
-- version without registering anything.
--
-- Lifecycle: load() resolves requirements in dependency order and calls setup
-- once; unload() refuses while another loaded extension depends on it and
-- calls teardown; dispose() unloads everything in reverse load order.
-- Everything is per-instance: several applications in one process never share
-- a registry.

local M = {}

local Registry = {}
Registry.__index = Registry

local PRODUCT = "termlib"

local function fail(message)
  error("termlib.plugin: " .. message, 0)
end

-- ---------------------------------------------------------------------------
-- versions
-- ---------------------------------------------------------------------------

--- Parse "1.2.3" (an optional suffix after - or + is ignored).
local function parse_version(value)
  local major, minor, patch = tostring(value):match("^(%d+)%.(%d+)%.(%d+)")
  if not major then return nil end
  return { tonumber(major), tonumber(minor), tonumber(patch) }
end
M.parse_version = parse_version

local function compare_versions(a, b)
  for i = 1, 3 do
    if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end
  end
  return 0
end
M.compare_versions = compare_versions

--- Pad a short constraint version ("1" or "1.2") to MAJOR.MINOR.PATCH.
local function pad_version(text)
  local major, minor, patch = tostring(text):match("^(%d+)%.?(%d*)%.?(%d*)")
  if not major then return nil end
  return string.format("%s.%s.%s", major,
    minor ~= "" and minor or "0", patch ~= "" and patch or "0")
end

--- A requirement is "name", "name>=1.0", "name~1.2", "name^1.2", "name=1.2.3",
-- "name<2". Returns name, operator, version.
local function parse_requirement(text)
  local name, op, version = tostring(text):match("^([%w_.%-]+)%s*([<>=~^]*)%s*(.-)$")
  if not name or name == "" then fail("malformed requirement '" .. tostring(text) .. "'") end
  if op == "" then return name, nil, nil end
  version = pad_version(version)
  if not version or not parse_version(version) then
    fail("requirement '" .. text .. "' has no valid version")
  end
  return name, op, version
end
M.parse_requirement = parse_requirement

--- True when `version` satisfies `operator` + `wanted`.
local function satisfies(version, operator, wanted)
  if not operator then return true end
  local have, want = parse_version(version), parse_version(wanted)
  if not have then return false end
  local order = compare_versions(have, want)
  if operator == ">=" then return order >= 0 end
  if operator == ">" then return order > 0 end
  if operator == "<=" then return order <= 0 end
  if operator == "<" then return order < 0 end
  if operator == "=" or operator == "==" then return order == 0 end
  if operator == "~" then
    return have[1] == want[1] and have[2] == want[2] and order >= 0
  end
  if operator == "^" then return have[1] == want[1] and order >= 0 end
  fail("unknown version operator '" .. tostring(operator) .. "'")
end
M.satisfies = satisfies

-- ---------------------------------------------------------------------------
-- registry
-- ---------------------------------------------------------------------------

--- opts: product version (defaults to termlib's own), ctx (shared context:
-- app, commands, theme, ...), product name (for embedders/tests).
function M.new(opts)
  opts = opts or {}
  local version = opts.version
  if not version and opts.product == nil then
    local ok, tui = pcall(require, "termlib")
    version = ok and tui.version or nil
  end
  return setmetatable({
    product = opts.product or PRODUCT,
    version = version,
    ctx = opts.ctx or {},
    entries = {},
    order = {},
    loaded = {},
    stack = {},
    failed = {},
  }, Registry)
end

function Registry:describe(entry)
  return string.format("%s %s (%s)", entry.name, entry.version, entry.kind or "plugin")
end

--- Register a descriptor. Returns it.
function Registry:register(descriptor)
  if type(descriptor) ~= "table" then fail("an extension descriptor must be a table") end
  local name = descriptor.name
  if type(name) ~= "string" or name == "" then fail("an extension needs a non-empty name") end
  if not parse_version(descriptor.version) then
    fail("extension '" .. name .. "' needs a MAJOR.MINOR.PATCH version")
  end
  if self.entries[name] then
    fail("duplicate extension '" .. name .. "' (already "
      .. self:describe(self.entries[name]) .. ")")
  end
  if descriptor.setup ~= nil and type(descriptor.setup) ~= "function" then
    fail("extension '" .. name .. "': setup must be a function")
  end
  if descriptor.teardown ~= nil and type(descriptor.teardown) ~= "function" then
    fail("extension '" .. name .. "': teardown must be a function")
  end
  local requires = {}
  for _, requirement in ipairs(descriptor.requires or {}) do
    local dep_name, op, version = parse_requirement(requirement)
    requires[#requires + 1] = { text = requirement, name = dep_name, op = op, version = version }
  end
  descriptor._requires = requires
  self.entries[name] = descriptor
  self.order[#self.order + 1] = name
  return descriptor
end

--- Load and register an extension module by name. `overrides` is merged into
-- the descriptor (a module may export a table shared by several registries).
function Registry:register_module(module, overrides)
  local ok, descriptor = pcall(require, module)
  if not ok then fail("extension module '" .. module .. "' failed to load: " .. tostring(descriptor)) end
  if type(descriptor) == "function" then descriptor = descriptor(self) end
  if type(descriptor) ~= "table" then
    fail("extension module '" .. module .. "' must return a descriptor table")
  end
  local copy = {}
  for k, v in pairs(descriptor) do copy[k] = v end
  copy.name = copy.name or module
  for k, v in pairs(overrides or {}) do copy[k] = v end
  return self:register(copy)
end

function Registry:get(name) return self.entries[name] end
function Registry:is_loaded(name) return self.loaded[name] ~= nil end

--- Registered extensions, in registration order, optionally filtered by kind.
function Registry:list(kind)
  local out = {}
  for _, name in ipairs(self.order) do
    local entry = self.entries[name]
    if not kind or entry.kind == kind then out[#out + 1] = entry end
  end
  return out
end

--- Names in load order (the reverse is the teardown order).
function Registry:loaded_names()
  local out = {}
  for index, name in ipairs(self.stack) do out[index] = name end
  return out
end

--- Version check for one requirement, without resolving anything.
function Registry:check_requirement(requirement, seen)
  local name = requirement.name
  if name == self.product then
    if self.version and not satisfies(self.version, requirement.op, requirement.version) then
      fail("'" .. requirement.text .. "' is not satisfied by " .. self.product .. " " .. self.version)
    end
    return true
  end
  local entry = self.entries[name]
  if not entry then
    fail("missing extension '" .. name .. "' required as '" .. requirement.text .. "'")
  end
  if not satisfies(entry.version, requirement.op, requirement.version) then
    fail("extension '" .. name .. "' is " .. entry.version
      .. ", which does not satisfy '" .. requirement.text .. "'")
  end
  return true
end

--- Dependency-ordered descriptor list for `name` (dependencies first).
-- Raises on a missing dependency, a version mismatch or a cycle.
function Registry:resolve(name)
  if not self.entries[name] then fail("unknown extension '" .. tostring(name) .. "'") end
  local state, out = {}, {}
  local visiting = {}
  local function visit(current)
    if state[current] == "done" then return end
    if state[current] == "visiting" then
      local chain = { current }
      local index = #visiting
      while index >= 1 and visiting[index] ~= current do
        table.insert(chain, 1, visiting[index])
        index = index - 1
      end
      table.insert(chain, 1, current)
      fail("extension dependency cycle: " .. table.concat(chain, " -> "))
    end
    state[current] = "visiting"
    visiting[#visiting + 1] = current
    local entry = self.entries[current]
    for _, requirement in ipairs(entry._requires or {}) do
      self:check_requirement(requirement)
      if self.entries[requirement.name] then visit(requirement.name) end
    end
    visiting[#visiting] = nil
    state[current] = "done"
    out[#out + 1] = entry
  end
  visit(name)
  return out
end

local function make_context(self, descriptor)
  local ctx = {}
  for key, value in pairs(self.ctx) do ctx[key] = value end
  ctx.registry = self
  ctx.entry = descriptor
  ctx.name = descriptor.name
  ctx.version = descriptor.version
  ctx.kind = descriptor.kind
  return ctx
end

--- Load an extension and its dependencies (once). Returns the descriptor.
function Registry:load(name)
  if self.loaded[name] then return self.entries[name] end
  if self.failed[name] then
    fail("extension '" .. name .. "' failed before: " .. self.failed[name])
  end
  local chain = self:resolve(name)
  for _, descriptor in ipairs(chain) do
    if not self.loaded[descriptor.name] then
      local ctx = make_context(self, descriptor)
      local handle
      if descriptor.setup then
        local ok, result = pcall(descriptor.setup, ctx)
        if not ok then
          self.failed[descriptor.name] = tostring(result)
          fail("extension '" .. descriptor.name .. "' setup failed: " .. tostring(result))
        end
        handle = result
      end
      self.loaded[descriptor.name] = { descriptor = descriptor, handle = handle, ctx = ctx }
      self.stack[#self.stack + 1] = descriptor.name
    end
  end
  return self.entries[name]
end

--- Load every registered extension (dependency order, registration order for
-- independent ones). Returns how many were loaded.
function Registry:load_all()
  local count = 0
  for _, name in ipairs(self.order) do
    if not self.loaded[name] then self:load(name); count = count + 1 end
  end
  return count
end

local function direct_dependents(self, name)
  local out = {}
  for _, loaded_name in ipairs(self.stack) do
    local entry = self.entries[loaded_name]
    for _, requirement in ipairs(entry._requires or {}) do
      if requirement.name == name then out[#out + 1] = loaded_name end
    end
  end
  return out
end

--- Unload an extension, refusing while a loaded extension depends on it.
function Registry:unload(name)
  local state = self.loaded[name]
  if not state then return false end
  local dependents = direct_dependents(self, name)
  if #dependents > 0 then
    fail("cannot unload '" .. name .. "': required by " .. table.concat(dependents, ", "))
  end
  if state.descriptor.teardown then
    local ok, err = pcall(state.descriptor.teardown, state.ctx, state.handle)
    if not ok then
      fail("extension '" .. name .. "' teardown failed: " .. tostring(err))
    end
  end
  self.loaded[name] = nil
  for index = #self.stack, 1, -1 do
    if self.stack[index] == name then table.remove(self.stack, index); break end
  end
  return true
end

--- Unload everything in reverse load order. Teardown errors are collected and
-- reported together; the registry is empty afterwards.
function Registry:dispose()
  local errors = {}
  for index = #self.stack, 1, -1 do
    local name = self.stack[index]
    local state = self.loaded[name]
    if state then
      if state.descriptor.teardown then
        local ok, err = pcall(state.descriptor.teardown, state.ctx, state.handle)
        if not ok then errors[#errors + 1] = name .. ": " .. tostring(err) end
      end
      self.loaded[name] = nil
    end
  end
  self.stack = {}
  if #errors > 0 then fail("teardown failed for " .. table.concat(errors, "; ")) end
end

M.Registry = Registry

return M
