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
    warnings = {},
    symbols = {},
    optimize = nil,
    options = {},
    option_map = {},
    tasks = {},
    task_map = {},
    requires = {},
    repositories = {},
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
  return util.join(self.rootdir, p)
end

function Project:mode()
  return self.config.mode or (self.option_map.mode and self.option_map.mode.default) or "release"
end

function Project:option_value(name)
  if self.config[name] ~= nil then return self.config[name] end
  local option = self.option_map[name]
  if option and option.default ~= nil then return option.default end
  -- built-in Xmake configuration values
  if name == "kind" then return "static" end
  if name == "mode" then return "release" end
  if name == "plat" then return "linux" end
  if name == "arch" then return "x86_64" end
  if name == "builddir" then
    return util.absolute(util.join(self.rootdir, "build"))
  end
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
  local current_task = nil

  local env = setmetatable({}, {
    __index = function(_, key)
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
    mkdir = function(dir) util.mkdir_p(dir) end,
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
        local target = util.join(base, pattern)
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
    local function push(item)
      if type(item) == "table" and item.name then
        local name = tostring(item.name)
        if name:match("^mode%.") or name:match("^plugin%.") then return end
        local list = current and current.rules or project.rules
        list[#list + 1] = item
        return
      end
      if type(item) == "table" then
        for _, sub in ipairs(item) do push(sub) end
        return
      end
      local name = tostring(item)
      if name:match("^mode%.") or name:match("^plugin%.") then return end
      local list = current and current.rules or project.rules
      list[#list + 1] = item
    end
    for _, item in ipairs({ ... }) do push(item) end
  end

  env.set_project = function(name) project.name = name end
  env.set_version = function(version) project.version = version end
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
  env.option = function(name, settings)
    if project.option_map[name] then
      error("duplicate option '" .. tostring(name) .. "'", 2)
    end
    local option = { name = name, values = {}, default = nil, description = nil }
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
  env.set_showmenu = function(value)
    if current_option then current_option.showmenu = value; return end
    error("set_showmenu() must be called inside option()", 2)
  end
  env.set_description = function(text)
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
    else
      error("luamake: import('" .. tostring(name) .. "') is not supported", 2)
    end
    -- Xmake's import() injects the module into the current scope; the scope
    -- here is the script environment.
    env[name:match("([^%.]+)$")] = module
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
    for _, dir in ipairs({ ... }) do project.moduledirs[#project.moduledirs + 1] = dir end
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
    "add_links", "add_linkdirs", "add_syslinks", "add_rpathdirs",
    "set_warnings", "set_optimize", "set_symbols", "set_targetdir",
    "set_basename", "set_prefixname", "set_suffixname", "add_options",
    "set_rundir", "set_strip", "set_fpmodels", "set_encodings", "set_exceptions",
    "add_headerfiles",
  }
  for _, name in ipairs(target_fns) do
    env[name] = function(...)
      local args = { ... }
      if name == "set_kind" or name == "set_outputdir" or name == "set_targetdir" then
        args[1] = project:expand(args[1])
      end
      if name == "add_files" or name == "remove_files" or name == "add_headerfiles"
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
      if current_task and name == "on_run" then
        current_task.on_run = args[1]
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
      if name == "add_includedirs" or name == "add_linkdirs" then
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
