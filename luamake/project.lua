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

-- Xmake scripts commonly use ("x"):trim(); extend the shared string table
-- once (same idiom as many Lua projects; documented in the compatibility doc).
if not string.trim then
  function string.trim(s)
    return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
  end
end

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
    warnings = {},
    symbols = {},
    optimize = nil,
    options = {},
    option_map = {},
    tasks = {},
    task_map = {},
    tests = {},
    requires = {},
    repositories = {},
    packages = {},
    package_defs = {},
    configvars = {},
    configfiles = {},
    rules = {},
    config = config or {},
    script_globals = {},
    loaded_scripts = {},
    name = nil,
    version = nil,
    toolchain = nil,
  }, Project)
end

function Project:path(p)
  -- An absolute path is already resolved: joining it under the project root
  -- would produce a wrong path (e.g. a depfile entry for /usr/include/x.h).
  if util.is_absolute(p) then return util.normalize(p) end
  return util.join(self.rootdir, p)
end

function Project:mode()
  return self.config.mode or (self.option_map.mode and self.option_map.mode.default) or "release"
end

--- Config variables that really apply: project-level ones plus those of
-- enabled options (Xmake's set_configvar inside option() is conditional).
function Project:effective_configvars()
  local vars = {}
  for name, value in pairs(self.configvars or {}) do vars[name] = value end
  -- after_check hooks can disable options (e.g. tbox: float disabled by micro)
  for _ = 1, 2 do
    for _, option in ipairs(self.options or {}) do
      if option.after_check then pcall(option.after_check, option) end
    end
  end
  for _, option in ipairs(self.options or {}) do
    if option.enabled and option:enabled() then
      for name, value in pairs(option.configvars or {}) do vars[name] = value end
    end
  end
  return vars
end

function Project:option_value(name)
  if self.config[name] ~= nil then return self.config[name] end
  local option = self.option_map[name]
  if option then
    -- Xmake runs the option checks before reading its value; before_check
    -- may disable the option (e.g. tbox disables packages when small is on).
    if not option._checked then
      option._checked = true
      if option.before_check then pcall(option.before_check, option) end
      if option.after_check then pcall(option.after_check, option) end
    end
    return option:value()
  end
  -- built-in Xmake configuration values
  if name == "kind" then return "static" end
  if name == "mode" then return "release" end
  if name == "plat" then return "linux" end
  if name == "arch" then return "x86_64" end
  if name == "builddir" or name == "buildir" then
    return util.absolute(util.join(self.rootdir, "build"))
  end
  if name == "projectdir" then return util.absolute(self.rootdir) end
  if name == "scriptdir" then return util.absolute(self._script_dir or self.rootdir) end
  return nil
end

--- Expand Xmake configuration variables such as "$(kind)" in a setting.
function Project:expand(value)
  if type(value) ~= "string" then return value end
  return (value:gsub("%$%(([%w_%.%-]+)%)", function(name)
    local v = self:option_value(name)
    return v ~= nil and tostring(v) or ""
  end))
end

function Project:load()
  local path = self:path(self.script)
  if not util.exists(path) then
    error("no " .. self.script .. " found in " .. self.rootdir, 0)
  end
  require("luamake.extension").begin(self)
  self:load_file(path)
  require("luamake.extension").finish()
  self:validate()
  return self
end

function Project:load_file(path)
  local env = self:make_env(path)
  -- A user build script is executable by design: the evaluator keeps it in the
  -- sandbox environment (and a native LuaMake keeps it on the dynamic backend).
  local chunk, err = require("luamake.evaluator").load_script(path, env)
  if not chunk then error(err, 0) end
  local previous_dir = self._script_dir
  self._script_dir = util.dirname(path)
  local ok, run_err = pcall(chunk)
  self._script_dir = previous_dir
  if not ok then
    error("xmake.lua: " .. tostring(run_err), 0)
  end
  return env
end

--- Find a script module in the project's module directories.
-- A dotted name resolves like Xmake's import(): the longest existing file
-- path wins and the remaining components are fields of that module, so
-- "actions.configure" can be a function inside actions.lua.
function Project:find_module(name)
  local parts = {}
  for part in tostring(name):gmatch("[^.]+") do parts[#parts + 1] = part end
  for _, dir in ipairs(self.moduledirs or {}) do
    -- A module directory may live outside the project (an installed
    -- extension): an absolute dir is not re-rooted under rootdir.
    local base = util.is_absolute(dir) and dir or util.join(self.rootdir, dir)
    for count = #parts, 1, -1 do
      local path = util.join(base, table.concat(parts, "/", 1, count) .. ".lua")
      if util.exists(path) then
        local fields = {}
        for index = count + 1, #parts do fields[#fields + 1] = parts[index] end
        return path, fields
      end
    end
  end
  return nil
end

--- Load a script module once; its environment holds its global functions.
-- Returns the module itself, or the requested field for a dotted name.
function Project:load_module(name)
  self.module_cache = self.module_cache or {}
  local path, fields = self:find_module(name)
  if not path then
    error("module not found: " .. tostring(name) .. " (use add_moduledirs)", 0)
  end
  local env = self.module_cache[path]
  if not env then
    env = self:make_env(path)
    -- A module is a user script: executable by design, sandboxed.
    local chunk, err = require("luamake.evaluator").load_script(path, env)
    if not chunk then error(err, 0) end
    local previous_dir = self._script_dir
    self._script_dir = util.dirname(path)
    local ok, result = pcall(chunk)
    self._script_dir = previous_dir
    if not ok then error("module " .. name .. ": " .. tostring(result), 0) end
    -- Both styles work: globals defined in the module, and `return M` (what
    -- a Lua author expects). A returned table wins over the environment.
    if type(result) == "table" then
      for key, value in pairs(result) do env[key] = value end
    end
    self.module_cache[path] = env
  end
  local value = env
  for _, field in ipairs(fields or {}) do
    value = value[field]
    if value == nil then
      error("module " .. tostring(name) .. " has no field '" .. field .. "'", 0)
    end
  end
  return value
end

--- Run a hook given as a module name: a dotted field function, or the
-- module's main() for a plain module (Xmake's on_config("module.name")).
function Project:run_module(name, ...)
  local value = self:load_module(name)
  if type(value) == "function" then return value(...) end
  if type(value) == "table" and type(value.main) == "function" then
    return value.main(...)
  end
  return nil
end

--- Run a target hook that may be a function or a module name string.
function Project:run_hook(hook, ...)
  if type(hook) == "function" then return hook(...) end
  if type(hook) == "string" then return self:run_module(hook, ...) end
  return nil
end

--- Run every target's on_load hooks (rule-level first, then target-level)
-- once, before on_config. Xmake calls on_load when the target is loaded; it
-- may inspect the configuration and add values to the target.
function Project:run_load_hooks()
  local rules_mod = require("luamake.rules")
  for _, target in ipairs(self.targets or {}) do
    if not target._load_ran then
      target._load_ran = true
      for _, entry in ipairs(target.rules or {}) do
        local rule_name = type(entry) == "table" and entry.name or entry
        local rule = rules_mod.registry[rule_name]
        if rule and rule.on_load then
          self:run_hook(rule.on_load, target)
        end
      end
      local hook = target.hooks and target.hooks.load
      if hook then self:run_hook(hook, target) end
    end
  end
end

--- Run every target's on_config hook (function or module name) once.
function Project:run_config_hooks()
  self:run_load_hooks()
  for _, target in ipairs(self.targets or {}) do
    local hook = target.hooks and target.hooks.config
    if hook and not target._config_ran then
      target._config_ran = true
      if type(hook) == "string" then
        self:run_module(hook, target)
      else
        hook(target)
      end
    end
  end
end

--- Generate add_configfiles() output at build time: on_config hooks can set
-- configvars (e.g. tbox's interface checks), so this cannot happen while the
-- project script is still being evaluated.
function Project:ensure_configs()
  if self._configs_done then return end
  self._configs_done = true
  self:run_config_hooks()
  if #(self.configfiles or {}) > 0 then
    require("luamake.configfiles").generate(self)
    require("luamake.glob").invalidate()
  end
end

local UNSUPPORTED = {
  add_asflags = true, add_configdirs = true,
  add_csflags = true, add_cxflags = true, add_dxflags = true,
  add_find_package = true, add_frameworks = true, add_mflags = true,
  add_orders = true, add_rpathdirs = true,
  add_rcflags = true, add_shflags = true, add_sysincludedirs = true,
  add_toolchains = true, add_forceincludes = true,
  set_basename = true, set_dependir = true,
  set_encodings = true, set_filename = true,
  set_optimize = true, set_pcheader = true, set_pcxxheader = true,
  set_plat = true, set_arch = true, set_prefixname = true,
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
  local current_task = nil

  local env = setmetatable({}, {
    __index = function(_, key)
      if current and current._is_package and current[key] ~= nil then
        local value = current[key]
        if type(value) == "function" then
          return function(...) return value(current, ...) end
        end
        return value
      end
      local value = _G[key]
      if value ~= nil then return value end
      local shared = project.script_globals[key]
      if shared ~= nil then return shared end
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

  -- Xmake expands builtin variables such as $(projectdir) in settings.
  -- Expand the string values of an argument list in place; option tables
  -- ({public=true}, {force=true}, ...) keep their keys untouched.
  local function expand_args(args)
    for i, value in ipairs(args) do
      if type(value) == "string" then
        args[i] = project:expand(value)
      elseif type(value) == "table" then
        for j, sub in ipairs(value) do
          if type(sub) == "string" then value[j] = project:expand(sub) end
        end
      end
    end
  end

  env.os = setmetatable({
    exec = function(cmd)
      local ok = util.exec(cmd)
      if not ok then error("command failed: " .. tostring(cmd), 2) end
    end,
    execv = function(program, args)
      local cmd = util.shell_quote(program)
      for _, value in ipairs(args or {}) do
        cmd = cmd .. " " .. util.shell_quote(tostring(value))
      end
      local ok = util.exec(cmd)
      if not ok then error("command failed: " .. cmd, 2) end
    end,
    iorun = function(cmd)
      return (util.exec_capture(cmd) or ""):gsub("%s+$", "")
    end,
    iorunv = function(program, args)
      local cmd = util.shell_quote(program)
      for _, value in ipairs(args or {}) do
        cmd = cmd .. " " .. util.shell_quote(tostring(value))
      end
      return (util.exec_capture(cmd) or ""):gsub("%s+$", "")
    end,
    mkdir = function(dir) util.mkdir_p(dir) end,
    -- Xmake's os.cp/mv/rm accept wildcard patterns (package recipes rely on
    -- it: os.cp("*.h", "include/stb")); shared with the package sandbox.
    cp = function(src, dst) require("luamake.osops").cp(src, dst) end,
    mv = function(src, dst) require("luamake.osops").mv(src, dst) end,
    rm = function(path) require("luamake.osops").rm(path) end,
    tryrm = function(path) require("luamake.osops").tryrm(path) end,
    isfile = function(path) return util.is_file(path) end,
    -- Xmake exposes both spellings; real projects use each of them.
    is_file = function(path) return util.is_file(path) end,
    isdir = function(path) return util.is_dir(path) end,
    is_dir = function(path) return util.is_dir(path) end,
    curdir = function() return (util.exec_capture("pwd") or "."):gsub("%s+$", "") end,
    -- Directory of the script being evaluated (Xmake semantics).
    scriptdir = function() return project._script_dir or project.rootdir end,
    default_njob = function()
      local count = tonumber(((util.exec_capture("nproc") or ""):match("%d+")))
      return count or 4
    end,
    host = function() return toolchain.os() end,
    arch = function() return toolchain.arch() end,
    files = function(pattern)
      return require("luamake.glob").expand(project._script_dir or ".", pattern)
    end,
    dirs = function(pattern)
      local base = project._script_dir or "."
      local glob = require("luamake.glob")
      local out = util.exec_capture("find " .. util.shell_quote(base) .. " -type d 2>/dev/null") or ""
      local dirs = {}
      for line in out:gmatch("[^\n]+") do
        local rel = util.relative(base, line)
        if rel ~= "." and glob.match(pattern, rel) then dirs[#dirs + 1] = rel end
      end
      table.sort(dirs)
      return dirs
    end,
  }, { __index = os })

  -- xmake extends the standard io module in scripts.
  env.io = setmetatable({
    readfile = function(path) return util.read_file(path) end,
    writefile = function(path, data) util.write_file(path, data) end,
  }, { __index = io })

  -- subset of xmake's path module
  env.path = {
    directory = util.dirname,
    filename = util.basename,
    basename = util.basename,
    join = util.join,
    extension = util.extension,
    normalize = util.normalize,
    is_absolute = util.is_absolute,
    relative = util.relative,
  }

  -- xmake extensions used by project modules (table.join) and the coloured
  -- print helper. The table shadow only affects this script scope.
  local std_table = table
  env.table = setmetatable({
    join = function(...)
      local out = {}
      for _, list in ipairs({ ... }) do
        for key, value in pairs(list) do
          if type(key) == "number" then out[#out + 1] = value else out[key] = value end
        end
      end
      return out
    end,
  }, { __index = std_table })
  env.cprint = function(fmt, ...)
    local msg = tostring(fmt):gsub("%${[%w_%.]+}", "")
    local ok, formatted = pcall(string.format, msg, ...)
    print(ok and formatted or msg)
  end

  env.target = function(name)
    if project.target_map[name] then
      error("duplicate target '" .. tostring(name) .. "'", 2)
    end
    local target = Target.new(name, project)
    target.scriptdir = project._script_dir or project.rootdir
    project.targets[#project.targets + 1] = target
    project.target_map[name] = target
    current = target
    current_option = nil
    current_rule = nil
    return target
  end

  -- Xmake's scoped form: target("x") ... target_end(). The next target()
  -- already switches scope; this only closes the current one.
  env.target_end = function()
    current = nil
    return nil
  end

  -- Vector extensions apply to the current target, or become a default for
  -- targets defined later (like every other project-scope setting).
  env.add_vectorexts = function(...)
    if current then return current:add_vectorexts(...) end
    project.defaults = project.defaults or {}
    local list = project.defaults.add_vectorexts or {}
    project.defaults.add_vectorexts = list
    for _, value in ipairs({ ... }) do list[#list + 1] = { value } end
  end

  env.includes = function(...)
    for _, pattern in ipairs({ ... }) do
      -- _script_dir is the directory of the script currently being executed
      -- (set by load_file), so nested includes resolve relative to their own
      -- xmake.lua rather than to the process working directory.
      local base = project._script_dir or "."
      if tostring(pattern):find("[*?[]") then
        for _, file in ipairs(require("luamake.glob").expand(base, pattern)) do
          project:load_file(util.join(base, file))
        end
      else
        local target = util.is_absolute(pattern) and pattern or util.join(base, pattern)
        if util.is_dir(target) then
          target = util.join(target, "xmake.lua")
        end
        if not util.exists(target) then
          -- Xmake warns and continues when an included script is absent (the
          -- "co" project includes a "bms" directory that only exists with
          -- submodules checked out).
          require("luamake.log").warn("includes: cannot find " .. target)
        elseif not project.loaded_scripts[target] then
          -- Xmake evaluates an included script once even if it is included
          -- from several places (apue-xmake includes "mytools" twice).
          project.loaded_scripts[target] = true
          -- Restore the caller's target scope afterwards: a helper function
          -- defined in the root script may create targets while an included
          -- script runs, but root-level settings after includes() must not
          -- leak into the last included target.
          local previous = current
          project:load_file(target)
          current = previous
        end
      end
    end
  end

  env.add_rules = function(...)
    local Target = require("luamake.target")
    local function push(item)
      if type(item) == "table" and item.name then
        local name = tostring(item.name)
        if Target.is_builtin_rule(name) then return end
        local list = current and current.rules or project.rules
        list[#list + 1] = item
        return
      end
      if type(item) == "table" then
        for _, sub in ipairs(item) do push(sub) end
        return
      end
      local name = tostring(item)
      if Target.is_builtin_rule(name) then return end
      local list = current and current.rules or project.rules
      list[#list + 1] = item
    end
    for _, item in ipairs({ ... }) do push(item) end
  end

  env.set_project = function(name) project.name = name end
  -- Target grouping is cosmetic (IDE/menu organisation): record it.
  env.set_group = function(name)
    if current then return current:set_group(name) end
    project.group = name
  end
  env.set_version = function(version, opt)
    project.version = version
    if type(opt) == "table" and opt.build then
      -- Xmake expands the build pattern at configure time (e.g. "%Y%m%d").
      local ok, value = pcall(os.date, opt.build)
      if ok then project.version_build = value end
    end
  end
  env.set_configvar = function(name, value)
    if current and current._is_package then
      return current:set_configvar(name, value)
    end
    if current_option then
      current_option.configvars[tostring(name)] = value
      return
    end
    project.configvars[tostring(name)] = value
  end
  env.set_configdir = function(dir)
    project.configdir = script_path(project:expand(dir))
  end
  env.add_configfiles = function(...)
    local args = { ... }
    local shared_opt
    local last = args[#args]
    if type(last) == "table" and not last[1] and not last.pattern then
      shared_opt = table.remove(args)
    end
    local function add(pattern, opt)
      project.configfiles[#project.configfiles + 1] = {
        pattern = pattern,
        opt = opt or shared_opt,
        scriptdir = project._script_dir or ".",
      }
    end
    for _, item in ipairs(args) do
      if type(item) == "table" then
        if item[1] then
          for _, sub in ipairs(item) do add(sub) end
        else
          add(item.pattern or item[1], item)
        end
      else
        add(item)
      end
    end
  end
  env.set_config = function(name, value)
    project.config[name] = value
  end
  -- Minimum Xmake version requested by a project. luamake is not Xmake, but
  -- the declaration is accepted and recorded so real projects load; a project
  -- requiring a future API still fails later on the missing API itself.
  env.set_xmakever = function(version)
    project.xmakever = tostring(version)
  end
  -- Build policies tune Xmake internals. luamake records them so real
  -- projects load; policies that would change luamake behaviour are listed
  -- in docs/xmake-compatibility.md and are not silently pretended.
  env.set_policy = function(name, value)
    if current and current._is_package then return current:set_policy(name, value) end
    project.policies = project.policies or {}
    project.policies[tostring(name)] = value == nil and true or value
  end
  env.set_languages = function(...)
    for _, lang in ipairs({ ... }) do project.languages[#project.languages + 1] = lang end
  end
  env.set_toolchains = function(name)
    if current then return current:set_toolchains(name) end
    project.toolchain = name
  end
  env.set_toolchain = function(name)
    if current then return current:set_toolchain(name) end
    project.toolchain = name
  end

  -- options ----------------------------------------------------------------
  local Option = {}
  Option.__index = Option
  function Option:enabled()
    if self._forced ~= nil then return self._forced end
    local value = self.project and self.project.config[self.name]
    if value ~= nil then return value ~= false and value ~= "false" end
    return self.default == true
  end
  function Option:enable(value) self._forced = value ~= false end
  function Option:dep(name) return self.project and self.project.option_map[name] end
  function Option:value()
    if self._forced ~= nil then return self._forced end
    local value = self.project and self.project.config[self.name]
    if value ~= nil then return value end
    return self.default
  end
  function Option:values() return self.value_list or {} end

  env.option = function(name, settings)
    if project.option_map[name] then
      error("duplicate option '" .. tostring(name) .. "'", 2)
    end
    local option = setmetatable({
      name = name, values = {}, default = nil, description = nil,
      configvars = {}, deps = {}, project = project,
    }, Option)
    if type(settings) == "table" then
      for key, value in pairs(settings) do option[key] = value end
    end
    project.option_map[name] = option
    project.options[#project.options + 1] = option
    -- New-style option("name", {...}) is complete on that line; only the old
    -- option() ... option_end() form keeps an open scope.
    if type(settings) == "table" then
      current_option = nil
    else
      current_option = option
    end
    return option
  end
  env.option_end = function() current_option = nil end
  env.set_default = function(value)
    if current_option then
      current_option.default = value
    elseif current then
      current:set_default(value)
    else
      -- Project scope: Xmake applies it to the targets defined afterwards.
      project.default_value = value
    end
  end
  env.set_values = function(...)
    if current_option then
      for _, v in ipairs({ ... }) do current_option.values[#current_option.values + 1] = v end
      return
    end
    error("set_values() must be called inside option()", 2)
  end
  env.format = function(fmt, ...) return string.format(fmt, ...) end
  env.vformat = env.format
  env.set_category = function(value)
    if current_option then current_option.category = value; return end
    if current_package then return end
  end
  env.is_config = function(name, value)
    local current_value = project:option_value(name)
    if value == nil then return current_value ~= nil end
    return tostring(current_value) == tostring(value)
  end
  env.is_kind = function(...)
    local kind = (current and current.kind) or project:option_value("kind")
    for _, name in ipairs({ ... }) do if kind == name then return true end end
    return false
  end
  env.has_package = function(name)
    local wanted = tostring(name)
    -- Xmake: true when the package was required (add_requires), not merely
    -- named in add_packages(); tbox calls add_packages for every optional
    -- package and then asks has_package.
    for _, req in ipairs(project.requires or {}) do
      local req_name = type(req) == "table" and req.name or tostring(req):match("^([%w_%-%.]+)")
      if req_name == wanted then return true end
    end
    return false
  end
  env.after_check = function(fn)
    if current_option then current_option.after_check = fn; return end
    error("after_check() must be called inside option()", 2)
  end
  env.before_check = function(fn)
    if current_option then current_option.before_check = fn; return end
    error("before_check() must be called inside option()", 2)
  end
  -- Capability checks from trycheck: they matter for auto-detection in Xmake;
  -- here the host toolchain is assumed capable and the option stays as set.
  for _, name in ipairs({ "add_ctypes", "add_cincludes", "add_cfuncs",
    "add_cxxincludes", "add_cxxfuncs", "add_csnippets", "add_cxxsnippets",
    "add_ldflags", "add_shflags" }) do
    env[name] = function() end
  end
  env.set_showmenu = function(value)
    if current_option then current_option.showmenu = value; return end
    error("set_showmenu() must be called inside option()", 2)
  end
  env.set_description = function(text)
    if current and current._is_package then return current:set_description(text) end
    if current_option then current_option.description = text; return end
    error("set_description() must be called inside option()", 2)
  end

  -- rules ------------------------------------------------------------------
  env.task = function(name)
    local task = { name = name }
    project.tasks[#project.tasks + 1] = task
    project.task_map[name] = task
    current_task = task
    current = nil
    return task
  end
  env.task_end = function() current_task = nil end
  env.set_menu = function(menu)
    if current_task then current_task.menu = menu; return end
    error("set_menu() must be called inside task()", 2)
  end
  env.import = function(name)
    local module
    if name == "core.project.task" then
      module = {
        run = function(task_name, opts)
          if task_name == "run" then
            require("luamake.tasks").run(project, { (opts and opts.target) or "" }, {})
          else
            error("luamake: task.run('" .. tostring(task_name) .. "') is not supported", 2)
          end
        end,
      }
    elseif name == "core.base.option" then
      module = { get = function(key) return project:option_value(key) end }
    elseif name == "async.runjobs" or name == "private.async.runjobs" then
      module = function(_, fn, opt)
        opt = opt or {}
        for index = 1, (opt.total or 1) do fn(index) end
      end
    elseif name:match("^package%.tools%.") then
      module = require("luamake.pkgdef").import_module(name)
      if not module then
        error("luamake: import('" .. tostring(name) .. "') is not supported", 2)
      end
    elseif project:find_module(name) then
      module = project:load_module(name)
    else
      error("luamake: import('" .. tostring(name) .. "') is not supported", 2)
    end
    -- Xmake's import() injects the module into the current scope; the scope
    -- here is the script environment.
    env[name:match("([^%.]+)$")] = module
    if type(module) == "table" then
      for key, value in pairs(module) do
        if env[key] == nil then env[key] = value end
      end
    end
    return module
  end
  env.rule = function(name)    local rule = rules.new(name)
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
  -- on_load runs when a target that uses the rule is loaded (before
  -- on_config). Target scope is accepted too, like Xmake.
  env.on_load = function(fn)
    if current_rule then current_rule.on_load = fn; return end
    if current then current:on_load(fn); return end
    error("on_load() must be called inside rule() or after target()", 2)
  end
  env.on_plan_file = function(fn)
    if not current_rule then error("on_plan_file() must be called inside rule()", 2) end
    current_rule.on_plan_file = fn
  end
  env.on_link = function(fn)
    if current_rule then current_rule.on_link = fn; return end
    if current then current:on_link(fn); return end
    error("on_link() must be called inside rule() or after target()", 2)
  end

  -- query helpers ----------------------------------------------------------
  env.is_os = function(...)
    local host = toolchain.os()
    for _, name in ipairs({ ... }) do
      local wanted = (name == "osx") and "macosx" or name
      if host == wanted then return true end
    end
    return false
  end
  env.is_plat = env.is_os
  -- Xmake's is_host() asks whether the requested platform is the host one;
  -- this builder only targets the host, so it is the same comparison.
  env.is_host = function(...)
    if select("#", ...) == 0 then return true end
    return env.is_os(...)
  end
  env.is_cross = function() return false end
  env.is_arch = function(...)
    local arch = toolchain.arch()
    for _, name in ipairs({ ... }) do
      if arch == name then return true end
    end
    return false
  end
  env.is_mode = function(...)
    local mode = project:mode()
    for _, name in ipairs({ ... }) do
      if mode == name then return true end
    end
    return false
  end
  env.get_config = function(name) return project:option_value(name) end
  env.has_config = function(...)
    for _, name in ipairs({ ... }) do
      local value = project:option_value(name)
      if value then return true end
    end
    return false
  end

  env.add_plugindirs = function(...)
    project.plugindirs = project.plugindirs or {}
    for _, dir in ipairs({ ... }) do project.plugindirs[#project.plugindirs + 1] = dir end
  end
  env.add_moduledirs = function(...)
    project.moduledirs = project.moduledirs or {}
    for _, dir in ipairs({ ... }) do project.moduledirs[#project.moduledirs + 1] = script_path(dir) end
  end
  env.add_subdirs = function(...)
    for _, pattern in ipairs({ ... }) do
      for _, dir in ipairs(env.os.dirs(pattern)) do
        local file = util.join(project._script_dir or ".", dir, "xmake.lua")
        if util.exists(file) and not project.loaded_scripts[file] then
          project.loaded_scripts[file] = true
          local previous = current
          project:load_file(file)
          current = previous
        end
      end
    end
  end

  env.add_requires = function(...)
    local args = { ... }
    local opts
    -- Xmake: add_requires("foo", "bar", {configs = {...}, optional = true})
    local last = args[#args]
    if type(last) == "table" and not last[1] and not last.name then
      opts = table.remove(args)
    end
    local function add(req)
      local name, constraint = tostring(req):match("^([%w_%-%.]+)%s*(.-)%s*$")
      if not name then error("invalid requirement: " .. tostring(req), 2) end
      project.requires[#project.requires + 1] = {
        name = name,
        constraint = constraint ~= "" and constraint or "*",
        configs = opts and opts.configs,
        optional = opts and opts.optional,
        system = opts and opts.system,
      }
    end
    for _, req in ipairs(args) do
      if type(req) == "table" then
        for _, sub in ipairs(req) do add(sub) end
      else
        add(req)
      end
    end
  end

  -- LOVE Native (experimental, opt-in): set_framework("love") selects it and
  -- love_project{} configures it. It is never an auto-detected default, and
  -- every other framework keeps working unchanged.
  env.set_framework = function(name)
    if name ~= "love" then error("unknown framework: " .. tostring(name), 2) end
    project.framework = name
  end
  env.love_project = function(desc)
    if type(desc) ~= "table" then error("love_project() expects a table", 2) end
    project.love = desc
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

  -- Inline Xmake-style package definitions (package("x") ... package_end()).
  -- The definition is stored on the project and installed by the package
  -- manager; see luamake/pkgdef.lua.
  env.package = function(name)
    local pkgdef = require("luamake.pkgdef")
    local def = pkgdef.new_definition(tostring(name))
    project.package_defs[tostring(name)] = def
    current = pkgdef.new_proxy(def)
    return def
  end
  env.package_end = function() current = nil end

  -- target-scoped setters --------------------------------------------------
  local target_fns = {
    "set_kind", "add_files", "remove_files", "add_deps", "add_packages",
    "set_outputdir", "set_basedir", "set_entryfile", "set_entrymodule",
    "on_run", "on_build", "before_build", "after_build",
    "before_run", "after_run", "on_config", "on_install", "on_clean",
    "before_install", "after_install", "before_clean", "after_clean",
    "before_link", "after_link",
    "add_links", "add_linkdirs", "add_syslinks", "add_rpathdirs",
    "set_warnings", "set_optimize", "set_symbols", "set_targetdir",
    "set_basename", "set_prefixname", "set_suffixname", "add_options",
    "set_rundir", "set_runargs", "set_strip", "set_fpmodels", "set_encodings", "set_exceptions",
    "set_extension", "set_runtimes",
    "add_headerfiles", "add_generator", "set_installdir", "set_lua_backend",
  }
  for _, name in ipairs(target_fns) do
    env[name] = function(...)
      local args = { ... }
      expand_args(args)
      if name == "set_kind" or name == "set_outputdir" or name == "set_targetdir" then
        args[1] = project:expand(args[1])
      end
      local package_scope = current and current._is_package
      if name == "add_generator" and type(args[2]) == "table" then
        for _, field in ipairs({ "inputs", "outputs" }) do
          if type(args[2][field]) == "table" then
            for i, value in ipairs(args[2][field]) do
              args[2][field][i] = script_path(value)
            end
          end
        end
      elseif not package_scope
        and (name == "add_files" or name == "remove_files" or name == "add_headerfiles"
          or name == "set_entryfile" or name == "set_basedir") then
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
      if current_task and name == "on_run" then
        current_task.on_run = args[1]
        return
      end
      if current_option and name == "add_deps" then
        for _, value in ipairs(args) do current_option.deps[#current_option.deps + 1] = value end
        return
      end
      if current then
        return current[name](current, unpack(args))
      end
      -- Project scope: Xmake keeps these as defaults for targets defined
      -- afterwards (e.g. set_kind/add_deps before the first target()).
      project.defaults = project.defaults or {}
      local list = project.defaults[name] or {}
      project.defaults[name] = list
      list[#list + 1] = args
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
      expand_args(args)
      local package_scope = current and current._is_package
      if not package_scope and (name == "add_includedirs" or name == "add_linkdirs") then
        for i, value in ipairs(args) do
          if type(value) == "string" then
            args[i] = script_path(project:expand(value))
          end
        end
      end
      if current_option then
        current_option.flags = current_option.flags or {}
        local list = current_option.flags[field] or {}
        current_option.flags[field] = list
        for _, value in ipairs(args) do
          if type(value) == "table" then
            for _, sub in ipairs(value) do list[#list + 1] = sub end
          else
            list[#list + 1] = value
          end
        end
        return
      end
      if current then
        return current[name](current, unpack(args))
      end
      local list = project[field]
      for _, value in ipairs(args) do
        if type(value) == "table" then
          for _, sub in ipairs(value) do list[#list + 1] = sub end
        else
          list[#list + 1] = value
        end
      end
    end
  end

  -- cxflags apply to both C and C++ sources (Xmake semantics)
  env.add_languages = env.set_languages
  env.add_cxflags = function(...)
    local args = { ... }
    expand_args(args)
    local function push(list)
      for _, value in ipairs(args) do
        if type(value) == "string" then list[#list + 1] = value end
      end
    end
    if current_option then
      current_option.flags = current_option.flags or {}
      for _, field in ipairs({ "cflags", "cxxflags" }) do
        current_option.flags[field] = current_option.flags[field] or {}
        push(current_option.flags[field])
      end
      return
    end
    if current then
      push(current.cflags)
      push(current.cxxflags)
      return
    end
    push(project.cflags)
    push(project.cxxflags)
  end

  -- mxflags/oxflags are Xmake aliases (macro + objc); only C/C++ is native here.
  env.add_mxflags = env.add_cxflags

  env.add_tests = function(name, command, opt)
    project.tests[#project.tests + 1] = {
      name = name,
      command = command,
      runargs = opt and opt.runargs,
    }
  end

  env.add_installfiles = function(...)
    project.installfiles = project.installfiles or {}
    for _, item in ipairs({ ... }) do
      if type(item) == "table" then
        for _, sub in ipairs(item) do project.installfiles[#project.installfiles + 1] = sub end
      else
        project.installfiles[#project.installfiles + 1] = item
      end
    end
  end

  -- project-or-target setters with real compiler semantics
  env.set_warnings = function(...)
    if current then return current:set_warnings(...) end
    for _, value in ipairs({ ... }) do
      if type(value) == "table" then
        for _, sub in ipairs(value) do project.warnings[#project.warnings + 1] = sub end
      else
        project.warnings[#project.warnings + 1] = value
      end
    end
  end
  env.set_symbols = function(...)
    if current then return current:set_symbols(...) end
    for _, value in ipairs({ ... }) do
      if type(value) == "table" then
        for _, sub in ipairs(value) do project.symbols[#project.symbols + 1] = sub end
      else
        project.symbols[#project.symbols + 1] = value
      end
    end
  end
  env.set_optimize = function(value)
    if current then return current:set_optimize(value) end
    project.optimize = value
  end

  -- Included scripts share their global assignments with the root script
  -- (Xmake evaluates a project in one global scope). Assignments go to a
  -- project-level table; reads fall back to it after the standard library.
  local base_index = getmetatable(env).__index
  setmetatable(env, {
    __index = base_index,
    __newindex = function(_, key, value)
      project.script_globals[key] = value
    end,
  })

  return env
end

function Project:validate()
  if #self.targets == 0 then
    -- Xmake treats a project with no targets as a successful no-op; erroring
    -- here classified authentic projects (TinyNetFlow's root script only calls
    -- set_project) as incompatible even though the reference builds them.
    log.warn("xmake.lua defines no targets; nothing to build")
    return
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
    if target.kind ~= "phony" and target.kind ~= "headeronly" and #target.files == 0 then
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
