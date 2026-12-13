-- luamake: target descriptor with the xmake-style builder methods.

local M = {}

local unpack = table.unpack or unpack

local KINDS = {
  binary = true, bundle = true, static = true,
  shared = true, test = true, phony = true, headeronly = true,
}

local Target = {}
Target.__index = Target
M.Target = Target
M.kinds = KINDS

function Target.new(name, project)
  local target = setmetatable({
    name = name,
    project = project,
    kind = nil,
    files = {},
    removed_files = {},
    deps = {},
    rules = {},
    includedirs = {},
    defines = {},
    cflags = {},
    cxxflags = {},
    ldflags = {},
    links = {},
    linkdirs = {},
    languages = {},
    default = project.default_value == true,
    hooks = {},
  }, Target)
  -- Xmake project-scope target settings become defaults for every target
  -- defined afterwards.
  for method, calls in pairs(project.defaults or {}) do
    for _, args in ipairs(calls) do
      target[method](target, unpack(args))
    end
  end
  return target
end

local function append_all(list, ...)
  for _, item in ipairs({ ... }) do
    if type(item) == "table" then
      for _, sub in ipairs(item) do list[#list + 1] = sub end
    else
      list[#list + 1] = item
    end
  end
end

function Target:set_kind(kind)
  if not KINDS[kind] then
    error("target '" .. self.name .. "': invalid kind '" .. tostring(kind)
      .. "' (expected binary, bundle, static, shared, test or phony)", 2)
  end
  self.kind = kind
  return self
end

function Target:add_files(...) append_all(self.files, ...); return self end
function Target:add_options(...)
  self.option_names = self.option_names or {}
  append_all(self.option_names, ...)
  return self
end
function Target:add_deps(...) append_all(self.deps, ...); return self end
function Target:add_packages(...)
  self.packages = self.packages or {}
  for _, item in ipairs({ ... }) do
    if type(item) == "table" then
      if item.name then
        self.packages[#self.packages + 1] = item
      else
        -- Xmake: add_packages("foo", {configs = {...}}) attaches the options
        -- to the last package.
        local last = self.packages[#self.packages]
        if not last then error("add_packages(): options without a package", 2) end
        last.configs = last.configs or {}
        for key, value in pairs(item.configs or item) do last.configs[key] = value end
      end
    else
      local name, constraint = tostring(item):match("^([%w_%-%.]+)%s*(.-)%s*$")
      self.packages[#self.packages + 1] = { name = name, constraint = constraint ~= "" and constraint or "*" }
    end
  end
  return self
end
function Target:add_rpathdirs(...)
  self.rpathdirs = self.rpathdirs or {}
  append_all(self.rpathdirs, ...)
  return self
end
local XMAKE_BUILTIN_RULE = {
  "mode%.", "plugin%.", "utils%.", "cxx%.", "asm%.", "lex%.", "yacc%.",
  "flex%.", "bison%.", "vscode%.", "gnu%.", "cl%.", "mingw%.", "auto%.",
  "platform%.", "toolchain%.",
}

local function is_xmake_builtin_rule(name)
  for _, prefix in ipairs(XMAKE_BUILTIN_RULE) do
    if name:match("^" .. prefix) then return true end
  end
  return false
end
Target.is_builtin_rule = is_xmake_builtin_rule

function Target:add_rules(...)
  for _, rule in ipairs({ ... }) do
    local name = type(rule) == "table" and rule.name or tostring(rule)
    -- Xmake builtin rules (modes, IDE plugins, install helpers, C++ module
    -- scanners) are not build rules here: modes are luamake's mode flags and
    -- the rest only affect install/IDE output or languages we do not claim.
    if not is_xmake_builtin_rule(name) then
      self.rules[#self.rules + 1] = rule
    end
  end
  return self
end
function Target:add_includedirs(...) append_all(self.includedirs, ...); return self end
function Target:add_headerfiles(...) append_all(self.headerfiles or {}, ...); return self end

--- xmake-style target:add("objectfiles", path, ...) for custom rules.
function Target:add(kind, ...)
  if kind == "objectfiles" then
    self.extra_objects = self.extra_objects or {}
    append_all(self.extra_objects, ...)
    return self
  end
  error("luamake: target:add('" .. tostring(kind) .. "') is not supported", 2)
end
function Target:add_defines(...) append_all(self.defines, ...); return self end
function Target:add_cflags(...) append_all(self.cflags, ...); return self end
function Target:add_cxxflags(...) append_all(self.cxxflags, ...); return self end
function Target:add_ldflags(...) append_all(self.ldflags, ...); return self end
function Target:add_links(...) append_all(self.links, ...); return self end
function Target:add_linkdirs(...) append_all(self.linkdirs, ...); return self end
function Target:add_syslinks(...) append_all(self.links, ...); return self end
function Target:set_languages(...) append_all(self.languages, ...); return self end
function Target:set_warnings(...)
  self.warnings = self.warnings or {}
  append_all(self.warnings, ...)
  return self
end
function Target:set_optimize(value)
  self.optimize = value
  return self
end
function Target:set_symbols(...)
  self.symbols = self.symbols or {}
  append_all(self.symbols, ...)
  return self
end
function Target:set_targetdir(dir) self._outputdir = dir; return self end
function Target:set_rundir(dir) self.rundir = dir; return self end
function Target:set_runargs(...)
  self.runargs = self.runargs or {}
  append_all(self.runargs, ...)
  return self
end
function Target:set_strip(value) self.strip = value; return self end
function Target:set_fpmodels(value) self.fpmodels = value; return self end
function Target:set_encodings(...)
  self.encodings = self.encodings or {}
  append_all(self.encodings, ...)
  return self
end
function Target:set_exceptions(value) self.exceptions = value; return self end
function Target:set_basename(name) self.basename = name; return self end
function Target:set_extension(ext)
  ext = tostring(ext)
  if ext ~= "" and ext:sub(1, 1) ~= "." then ext = "." .. ext end
  self.extension = ext
  return self
end
function Target:set_prefixname(name) self.prefixname = name; return self end
function Target:set_suffixname(name) self.suffixname = name; return self end
function Target:set_toolchains(name) self.toolchain = name; return self end
function Target:set_toolchain(name) self.toolchain = name; return self end
function Target:set_runtimes(name) self.runtimes = name; return self end

function Target:remove_files(...)
  append_all(self.removed_files, ...)
  return self
end

function Target:set_outputdir(dir) self._outputdir = dir; return self end
function Target:set_basedir(dir) self._basedir = dir; return self end
function Target:set_entryfile(file) self.entryfile = file; return self end
function Target:set_entrymodule(mod) self.entrymodule = mod; return self end
function Target:set_default(value) self.default = value == nil or value ~= false; return self end

function Target:on_run(fn) self.hooks.run = fn; return self end
function Target:on_build(fn) self.hooks.build = fn; return self end
function Target:before_build(fn) self.hooks.before_build = fn; return self end
function Target:after_build(fn) self.hooks.after_build = fn; return self end
function Target:before_run(fn) self.hooks.before_run = fn; return self end
function Target:after_run(fn) self.hooks.after_run = fn; return self end
function Target:on_config(fn) self.hooks.config = fn; return self end
function Target:on_link(fn) self.hooks.link = fn; return self end
function Target:on_install(fn) self.hooks.install = fn; return self end
function Target:on_clean(fn) self.hooks.clean = fn; return self end

function Target:basedir()
  return self._basedir or "."
end

function Target:name() return self.name end
function Target:targetfile() return self:output_file() end
function Target:scriptdir() return self.scriptdir or self.project.rootdir end

function Target:outputdir()
  if self._outputdir then return self._outputdir end
  if self.kind == "binary" then return "build/bin" end
  if self.kind == "test" then return "build/tests" end
  if self.kind == "phony" or self.kind == "headeronly" then return nil end
  return "build/lib"
end

--- Main output path (relative to the project root), when there is one.
function Target:output_file()
  local dir = self:outputdir()
  if not dir then return nil end
  local base = self.basename or self.name
  if self.kind == "binary" then return dir .. "/" .. base .. (self.extension or "") end
  if self.kind == "bundle" then return dir .. "/" .. base .. ".lua" end
  if self.kind == "shared" then
    local prefix = self.prefixname
    if prefix == nil then prefix = "lib" end
    return dir .. "/" .. prefix .. base .. (self.extension or ".so")
  end
  return dir
end

function Target:entry()
  return self.entryfile or self.files[1]
end

--- Object file path for a source (stable, collision-free).
function Target:objectfile(source)
  local cache = require("luamake.cache")
  local sanitized = source:gsub("[^%w_%-]", "_"):gsub("%.lua$", "")
  local suffix = cache.hash(source):sub(1, 6)
  local dir = self:outputdir() or "build"
  return dir .. "/obj/" .. self.name .. "/" .. sanitized .. "-" .. suffix .. ".o"
end

--- Expand file patterns, apply removals and compute defaults.
function Target:resolve(project)
  local glob = require("luamake.glob")
  local seen = {}
  local files = {}
  for _, pattern in ipairs(self.files) do
    local matches = glob.expand(project.rootdir, pattern)
    for _, f in ipairs(matches) do
      if not seen[f] then
        seen[f] = true
        files[#files + 1] = f
      end
    end
  end
  for _, pattern in ipairs(self.removed_files) do
    local removed = {}
    for _, f in ipairs(glob.expand(project.rootdir, pattern)) do removed[f] = true end
    local kept = {}
    for _, f in ipairs(files) do
      if not removed[f] then kept[#kept + 1] = f end
    end
    files = kept
  end
  table.sort(files)
  self.files = files

  if self.entryfile then
    local present = {}
    for _, f in ipairs(files) do present[f] = true end
    if not present[self.entryfile]
       and require("luamake.util").exists(project:path(self.entryfile)) then
      self.files[#self.files + 1] = self.entryfile
    end
  end
  return self
end

return Target
