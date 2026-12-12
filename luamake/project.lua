-- luamake: loads and evaluates an xmake.lua style project description.
--
-- Trust model: xmake.lua is executable Lua code from the project itself. It is
-- given the full standard library; this is NOT a security sandbox. Dependencies
-- downloaded by the package manager are a separate trust decision (see
-- luamake/package.lua and docs/luamake.md).

local util = require("luamake.util")
local log = require("luamake.log")
local Target = require("luamake.target")
local rules = require("luamake.rules")
local toolchain = require("luamake.toolchain")

local unpack = table.unpack or unpack

local M = {}

local Project = {}
Project.__index = Project
M.Project = Project

function Project.new(rootdir, script, config)
  return setmetatable({
    rootdir = util.normalize(rootdir or "."),
    script = script or "xmake.lua",
    targets = {},
    target_map = {},
    includedirs = {},
    defines = {},
    cflags = {},
    cxxflags = {},
    ldflags = {},
    links = {},
    linkdirs = {},
    languages = {},
    options = {},
    option_map = {},
    requires = {},
    repositories = {},
    rules = {},
    config = config or {},
    name = nil,
    version = nil,
    toolchain = nil,
  }, Project)
end

function Project:path(p)
  return util.join(self.rootdir, p)
end

function Project:mode()
  return self.config.mode or (self.option_map.mode and self.option_map.mode.default) or "release"
end

function Project:option_value(name)
  if self.config[name] ~= nil then return self.config[name] end
  local option = self.option_map[name]
  return option and option.default or nil
end

function Project:load()
  local path = self:path(self.script)
  if not util.exists(path) then
    error("no " .. self.script .. " found in " .. self.rootdir, 0)
  end
  self:load_file(path)
  self:validate()
  return self
end

function Project:load_file(path)
  local env = self:make_env(path)
  local chunk, err
  if setfenv then
    chunk, err = loadfile(path)
    if chunk then setfenv(chunk, env) end
  else
    chunk, err = loadfile(path, "t", env)
  end
  if not chunk then error(err, 0) end
  local previous_dir = self._script_dir
  self._script_dir = util.dirname(path)
  local ok, run_err = pcall(chunk)
  self._script_dir = previous_dir
  if not ok then
    error("xmake.lua: " .. tostring(run_err), 0)
  end
end

local UNSUPPORTED = {
  add_asflags = true, add_configdirs = true, add_configfiles = true,
  add_csflags = true, add_cxflags = true, add_dxflags = true,
  add_find_package = true, add_frameworks = true, add_mflags = true,
  add_orders = true, add_packages = true, add_rpathdirs = true,
  add_rcflags = true, add_shflags = true, add_sysincludedirs = true,
  add_toolchains = true, add_vectorexts = true, add_forceincludes = true,
  set_basename = true, set_configvar = true, set_dependir = true,
  set_encodings = true, set_extension = true, set_filename = true,
  set_optimize = true, set_pcheader = true, set_pcxxheader = true,
  set_plat = true, set_arch = true, set_policy = true, set_prefixname = true,
  set_runtimes = true, set_strip = true, set_suffixname = true,
  set_symbols = true, set_targetdir = true, set_toolset = true,
  set_warnings = true, on_prepare = true, on_uninstall = true,
  before_link = true, after_link = true, before_clean = true, after_clean = true,
  add_imports = true, add_moduledirs = true, add_plugindirs = true,
  set_objectdir = true,
}

function Project:make_env(script_path)
  local project = self
  local current = nil
  local current_option = nil
  local current_rule = nil

  local env = setmetatable({}, {
    __index = function(_, key)
      local value = _G[key]
      if value ~= nil then return value end
      if UNSUPPORTED[key] then
        return function()
          error("luamake: xmake API '" .. key
            .. "' is not supported by this pure-Lua build tool", 2)
        end
      end
      return nil
    end,
  })

  -- Paths in a script are relative to that script's directory (xmake
  -- semantics), which matters for includes()/subprojects.
  local function script_path(value)
    if type(value) ~= "string" or util.is_absolute(value) then return value end
    local base = project._script_dir and util.relative(project.rootdir, project._script_dir) or "."
    if base == "." then return value end
    return util.join(base, value)
  end

  env.os = setmetatable({
    exec = function(cmd)
      local ok = util.exec(cmd)
      if not ok then error("command failed: " .. tostring(cmd), 2) end
    end,
    iorun = function(cmd)
      return (util.exec_capture(cmd) or ""):gsub("%s+$", "")
    end,
    mkdir = function(dir) util.mkdir_p(dir) end,
    host = function() return toolchain.os() end,
    arch = function() return toolchain.arch() end,
  }, { __index = os })

  -- subset of xmake's path module
  env.path = {
    directory = util.dirname,
    filename = util.basename,
    join = util.join,
    extension = util.extension,
    normalize = util.normalize,
    is_absolute = util.is_absolute,
  }

  env.target = function(name)
    if project.target_map[name] then
      error("duplicate target '" .. tostring(name) .. "'", 2)
    end
    local target = Target.new(name, project)
    project.targets[#project.targets + 1] = target
    project.target_map[name] = target
    current = target
    current_option = nil
    current_rule = nil
    return target
  end

  env.includes = function(pattern)
    local base = util.dirname(script_path)
    project:load_file(util.join(base, pattern))
  end

  env.add_rules = function(...)
    if current then return current:add_rules(...) end
    for _, item in ipairs({ ... }) do
      if type(item) == "table" then
        for _, sub in ipairs(item) do project.rules[#project.rules + 1] = sub end
      else
        project.rules[#project.rules + 1] = item
      end
    end
  end

  env.set_project = function(name) project.name = name end
  env.set_version = function(version) project.version = version end
  env.set_languages = function(...)
    for _, lang in ipairs({ ... }) do project.languages[#project.languages + 1] = lang end
  end
  env.set_toolchains = function(name) project.toolchain = name end

  -- options ----------------------------------------------------------------
  env.option = function(name)
    if project.option_map[name] then
      error("duplicate option '" .. tostring(name) .. "'", 2)
    end
    local option = { name = name, values = {}, default = nil, description = nil }
    project.option_map[name] = option
    project.options[#project.options + 1] = option
    current_option = option
    return option
  end
  env.option_end = function() current_option = nil end
  env.set_default = function(value)
    if current_option then
      current_option.default = value
    elseif current then
      current:set_default(value)
    else
      error("set_default() must be called inside option() or after target()", 2)
    end
  end
  env.set_values = function(...)
    if current_option then
      for _, v in ipairs({ ... }) do current_option.values[#current_option.values + 1] = v end
      return
    end
    error("set_values() must be called inside option()", 2)
  end
  env.set_description = function(text)
    if current_option then current_option.description = text; return end
    error("set_description() must be called inside option()", 2)
  end

  -- rules ------------------------------------------------------------------
  env.rule = function(name)
    local rule = rules.new(name)
    rules.register(rule)
    current_rule = rule
    return rule
  end
  env.rule_end = function() current_rule = nil end
  env.set_extensions = function(...)
    if not current_rule then error("set_extensions() must be called inside rule()", 2) end
    current_rule.extensions = {}
    for _, ext in ipairs({ ... }) do
      ext = tostring(ext)
      if ext:sub(1, 1) ~= "." then ext = "." .. ext end
      current_rule.extensions[#current_rule.extensions + 1] = ext
    end
  end
  env.on_build_file = function(fn)
    if not current_rule then error("on_build_file() must be called inside rule()", 2) end
    current_rule.on_build_file = fn
  end
  env.on_link = function(fn)
    if current_rule then current_rule.on_link = fn; return end
    if current then current:on_link(fn); return end
    error("on_link() must be called inside rule() or after target()", 2)
  end

  -- query helpers ----------------------------------------------------------
  env.is_os = function(name)
    local host = toolchain.os()
    if name == "macosx" or name == "osx" then name = "macosx" end
    return host == name
  end
  env.is_plat = env.is_os
  env.is_arch = function(name) return toolchain.arch() == name end
  env.is_mode = function(mode) return project:mode() == mode end
  env.get_config = function(name) return project:option_value(name) end

  env.add_requires = function(...)
    for _, req in ipairs({ ... }) do
      if type(req) == "table" then
        if req.configs then
          error("luamake: add_requires() with configs is not supported by this pure-Lua build tool", 2)
        end
        for _, sub in ipairs(req) do project.requires[#project.requires + 1] = sub end
      else
        project.requires[#project.requires + 1] = req
      end
    end
  end

  env.add_repositories = function(...)
    for _, item in ipairs({ ... }) do
      if type(item) == "table" then
        project.repositories[#project.repositories + 1] = item
      else
        local name, url = tostring(item):match("^(%S+)%s+(.+)$")
        if url then
          project.repositories[#project.repositories + 1] = { name = name, url = url }
        else
          project.repositories[#project.repositories + 1] = { url = tostring(item) }
        end
      end
    end
  end

  -- target-scoped setters --------------------------------------------------
  local target_fns = {
    "set_kind", "add_files", "remove_files", "add_deps",
    "set_outputdir", "set_basedir", "set_entryfile", "set_entrymodule",
    "on_run", "on_build", "before_build", "after_build",
    "before_run", "after_run", "on_config", "on_install", "on_clean",
    "add_links", "add_linkdirs", "add_syslinks", "set_toolchains", "set_toolchain",
    "add_headerfiles",
  }
  for _, name in ipairs(target_fns) do
    env[name] = function(...)
      if not current then
        error(name .. "() must be called after target()", 2)
      end
      local args = { ... }
      if name == "add_files" or name == "add_headerfiles"
        or name == "set_entryfile" or name == "set_basedir" then
        for i, value in ipairs(args) do
          if type(value) == "string" then
            args[i] = script_path(value)
          elseif type(value) == "table" then
            local converted = {}
            for k, sub in pairs(value) do
              converted[k] = type(sub) == "string" and script_path(sub) or sub
            end
            args[i] = converted
          end
        end
      end
      return current[name](current, unpack(args))
    end
  end

  -- functions valid for both project defaults and targets -------------------
  local shared_fns = {
    add_includedirs = "includedirs",
    add_defines = "defines",
    add_cflags = "cflags",
    add_cxxflags = "cxxflags",
    add_ldflags = "ldflags",
    add_links = "links",
    add_linkdirs = "linkdirs",
    add_syslinks = "links",
    set_languages = "languages",
  }
  for name, field in pairs(shared_fns) do
    env[name] = function(...)
      local args = { ... }
      if name == "add_includedirs" or name == "add_linkdirs" then
        for i, value in ipairs(args) do
          if type(value) == "string" then args[i] = script_path(value) end
        end
      end
      if current then return current[name](current, unpack(args)) end
      for _, item in ipairs(args) do
        if type(item) == "table" then
          for _, sub in ipairs(item) do project[field][#project[field] + 1] = sub end
        else
          project[field][#project[field] + 1] = item
        end
      end
    end
  end

  return env
end

function Project:validate()
  if #self.targets == 0 then
    error("xmake.lua defines no targets", 0)
  end
  for _, target in ipairs(self.targets) do
    if not target.kind then
      error("target '" .. target.name .. "' has no kind (use set_kind)", 0)
    end
  end
  for _, target in ipairs(self.targets) do
    for _, dep in ipairs(target.deps) do
      if not self.target_map[dep] then
        error("target '" .. target.name .. "' depends on unknown target '" .. dep .. "'", 0)
      end
    end
    -- project-scope rules apply to every target (xmake semantics)
    if #self.rules > 0 then
      local own = {}
      for _, name in ipairs(target.rules) do own[name] = true end
      for i = #self.rules, 1, -1 do
        if not own[self.rules[i]] then table.insert(target.rules, 1, self.rules[i]) end
      end
    end
    for _, rule_name in ipairs(target.rules) do
      if not rules.exists(rule_name) then
        error("target '" .. target.name .. "' uses unknown rule '" .. rule_name .. "'", 0)
      end
    end
  end
  -- dependency cycles
  require("luamake.graph").sort(self.targets, self.target_map)
  for _, target in ipairs(self.targets) do
    target:resolve(self)
    if target.kind ~= "phony" and #target.files == 0 then
      log.warn("target '" .. target.name .. "' has no files")
    end
  end
end

function Project:get(name)
  return self.target_map[name]
end

--- Targets marked default, or every target when none is marked.
function Project:default_targets()
  local out = {}
  for _, target in ipairs(self.targets) do
    if target.default then out[#out + 1] = target end
  end
  if #out == 0 then out = self.targets end
  return out
end

M.new = Project.new

return M
