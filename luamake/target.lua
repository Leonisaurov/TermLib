-- luamake: target descriptor with the xmake-style builder methods.

local M = {}

local util = require("luamake.util")
local glob = require("luamake.glob")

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
    public_includedirs = {},
    defines = {},
    public_defines = {},
    cflags = {},
    public_cflags = {},
    cxxflags = {},
    public_cxxflags = {},
    ldflags = {},
    public_ldflags = {},
    links = {},
    public_links = {},
    linkdirs = {},
    public_linkdirs = {},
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

--- Xmake flag lists take a trailing {public = true} option. Values marked
-- public are exported to dependent targets; private values stay local.
local function append_flags(target, list_name, public_name, ...)
  local args = { ... }
  local public = false
  local last = args[#args]
  if type(last) == "table" and last[1] == nil and last.public ~= nil then
    public = last.public == true
    table.remove(args)
  end
  local list = target[list_name]
  local public_list = target[public_name]
  local count = #list
  append_all(list, unpack(args))
  if public then
    for index = count + 1, #list do public_list[#public_list + 1] = list[index] end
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

--- Cosmetic grouping (IDE menus, install sections): recorded only.
function Target:set_group(name)
  self.group = name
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
function Target:add_includedirs(...)
  append_flags(self, "includedirs", "public_includedirs", ...)
  return self
end
function Target:add_headerfiles(...) append_all(self.headerfiles or {}, ...); return self end

--- Declare a code generator (luamake extension, not an Xmake API).
--   add_generator("name", {
--     inputs  = { "grammar.y" },          -- hashed for invalidation
--     outputs = { "build/gen/parser.c" }, -- declared artifacts
--     command = { "bison", "-o", "$(outputs)", "$(inputs)" },
--     -- or run = function(ctx) ... end (ctx.project/target/inputs/outputs)
--     signature = "optional extra string", -- include the generator's own state
--   })
-- The generator runs before the target compiles, is skipped when its inputs,
-- command and outputs are unchanged, and removes its outputs on failure.
function Target:add_generator(name, spec)
  spec = spec or {}
  spec.name = tostring(name)
  self.generators = self.generators or {}
  self.generators[#self.generators + 1] = spec
  return self
end

-- xmake-style target:add(kind, value, ...) for the common value kinds.
local ADD_FIELDS = {
  defines = "defines", includedirs = "includedirs", linkdirs = "linkdirs",
  links = "links", syslinks = "links", cflags = "cflags",
  cxxflags = "cxxflags", ldflags = "ldflags",
}

function Target:add(kind, ...)
  if kind == "objectfiles" then
    self.extra_objects = self.extra_objects or {}
    append_all(self.extra_objects, ...)
    return self
  elseif kind == "files" then
    return self:add_files(...)
  elseif kind == "packages" then
    return self:add_packages(...)
  elseif kind == "deps" then
    return self:add_deps(...)
  end
  local field = ADD_FIELDS[kind]
  if field then
    self[field] = self[field] or {}
    append_all(self[field], ...)
    return self
  end
  error("luamake: target:add('" .. tostring(kind) .. "') is not supported", 2)
end
-- Xmake vector-extension names mapped to compiler flags per architecture.
local VECTOR_EXTENSIONS = {
  x86_64 = {
    mmx = "-mmmx", sse = "-msse", sse2 = "-msse2", sse3 = "-msse3",
    ssse3 = "-mssse3", ["sse4.1"] = "-msse4.1", sse41 = "-msse4.1",
    ["sse4.2"] = "-msse4.2", sse42 = "-msse4.2", avx = "-mavx", avx2 = "-mavx2",
    fma = "-mfma", avx512f = "-mavx512f",
  },
  i386 = {
    mmx = "-mmmx", sse = "-msse", sse2 = "-msse2", sse3 = "-msse3",
    ssse3 = "-mssse3", ["sse4.1"] = "-msse4.1", sse41 = "-msse4.1",
    ["sse4.2"] = "-msse4.2", sse42 = "-msse4.2", avx = "-mavx", avx2 = "-mavx2",
  },
  aarch64 = { neon = "" },
  arm = { neon = "-mfpu=neon" },
}

function Target:add_vectorexts(...)
  local arch = require("luamake.toolchain").arch()
  local supported = VECTOR_EXTENSIONS[arch] or {}
  for _, item in ipairs({ ... }) do
    for _, name in ipairs(type(item) == "table" and item or { item }) do
      local key = tostring(name):lower()
      local flag = supported[key]
      if flag == nil then
        error("add_vectorexts: unsupported vector extension '" .. tostring(name)
          .. "' for architecture " .. arch, 2)
      end
      if flag ~= "" then
        self.cflags[#self.cflags + 1] = flag
        self.cxxflags[#self.cxxflags + 1] = flag
      end
    end
  end
  return self
end

function Target:add_defines(...)
  append_flags(self, "defines", "public_defines", ...)
  return self
end
function Target:add_cflags(...)
  append_flags(self, "cflags", "public_cflags", ...)
  return self
end
function Target:add_cxxflags(...)
  append_flags(self, "cxxflags", "public_cxxflags", ...)
  return self
end
function Target:add_ldflags(...)
  append_flags(self, "ldflags", "public_ldflags", ...)
  return self
end
function Target:add_links(...)
  append_flags(self, "links", "public_links", ...)
  return self
end
function Target:add_linkdirs(...)
  append_flags(self, "linkdirs", "public_linkdirs", ...)
  return self
end
function Target:add_syslinks(...)
  append_flags(self, "links", "public_links", ...)
  return self
end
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
function Target:set_installdir(dir) self.installdir = dir; return self end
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
function Target:set_lua_backend(name)
  name = tostring(name)
  if name ~= "lua" and name ~= "luajit" and name ~= "luanc" then
    error("target '" .. self.name .. "': invalid Lua backend '" .. name
      .. "' (expected lua, luajit or luanc)", 2)
  end
  self.lua_backend = name
  return self
end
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

-- Hooks accept optional platform filters before the function (Xmake style:
-- on_config("linux", fn)); a bare string names a script module instead.
local function last_function(...)
  local list = { ... }
  for index = #list, 1, -1 do
    if type(list[index]) == "function" then return list[index] end
  end
  for index = #list, 1, -1 do
    if type(list[index]) == "string" then return list[index] end
  end
  return nil
end

function Target:on_run(...) self.hooks.run = last_function(...); return self end
function Target:on_build(...) self.hooks.build = last_function(...); return self end
function Target:before_build(...) self.hooks.before_build = last_function(...); return self end
function Target:after_build(...) self.hooks.after_build = last_function(...); return self end
function Target:before_run(...) self.hooks.before_run = last_function(...); return self end
function Target:after_run(...) self.hooks.after_run = last_function(...); return self end
function Target:on_config(...) self.hooks.config = last_function(...); return self end
function Target:on_load(...) self.hooks.load = last_function(...); return self end
function Target:on_link(...) self.hooks.link = last_function(...); return self end
function Target:before_link(...) self.hooks.before_link = last_function(...); return self end
function Target:after_link(...) self.hooks.after_link = last_function(...); return self end
function Target:on_install(...) self.hooks.install = last_function(...); return self end
function Target:before_install(...) self.hooks.before_install = last_function(...); return self end
function Target:after_install(...) self.hooks.after_install = last_function(...); return self end
function Target:on_clean(...) self.hooks.clean = last_function(...); return self end
function Target:before_clean(...) self.hooks.before_clean = last_function(...); return self end
function Target:after_clean(...) self.hooks.after_clean = last_function(...); return self end

function Target:is_plat(...)
  local host = require("luamake.toolchain").os()
  for _, name in ipairs({ ... }) do
    if name == "osx" then name = "macosx" end
    if name == host then return true end
  end
  return false
end

function Target:has_tool(kind, ...)
  local project = self.project
  if not project then return false end
  local ok, tc = pcall(require("luamake.toolchain").resolve, project, self)
  if not ok or not tc then return false end
  local tool = kind == "cc" and tc.cc or (kind == "cxx" and tc.cxx or (kind == "ar" and tc.ar or tc.cc))
  local base = tostring(tool):match("([^/\\]+)$") or tostring(tool)
  base = base:gsub("%-%d+%.%d+%.%d+$", "")
  local aliases = {
    gcc = { "gcc", "cc" }, gxx = { "g++", "c++" },
    clang = { "clang" }, clangxx = { "clang++" },
    cl = { "cl" }, msvc = { "cl" },
  }
  for _, name in ipairs({ ... }) do
    for _, candidate in ipairs(aliases[name] or { name }) do
      if base == candidate or base:match("^" .. candidate:gsub("%+", "%%+") .. "$") then return true end
    end
  end
  return false
end

function Target:data(name)
  return (self._data or {})[name]
end

function Target:data_set(name, value)
  self._data = self._data or {}
  self._data[name] = value
end

--- Generic xmake target:set(kind, name, value). Only the kinds that affect
-- this builder are implemented; others are recorded.
function Target:set(kind, name, value)
  if kind == "configvar" then
    if self.project then self.project.configvars[name] = value end
    return
  end
  self._settings = self._settings or {}
  self._settings[kind] = self._settings[kind] or {}
  self._settings[kind][name] = value
end

function Target:get(kind, name)
  if kind == "configvar" and self.project then return self.project.configvars[name] end
  return (self._settings or {})[kind] and self._settings[kind][name]
end

--- Compile a C snippet with the target's toolchain (real feature detection).
function Target:check_csnippets(snippets, opt)
  opt = opt or {}
  local util = require("luamake.util")
  local project = self.project
  if not project then return false end
  local tc = require("luamake.toolchain").resolve(project, self)
  local dir = project:path("build/.checks/" .. self.name)
  util.mkdir_p(dir)
  local includes = ""
  if opt.includes then
    local list = type(opt.includes) == "table" and opt.includes or { opt.includes }
    for _, inc in ipairs(list) do includes = includes .. "#include <" .. inc .. ">\n" end
  end
  local flags = { "-I" .. util.shell_quote(project:path(".")) }
  for _, dir2 in ipairs(self.includedirs or {}) do flags[#flags + 1] = "-I" .. util.shell_quote(dir2) end
  for _, define in ipairs(self.defines or {}) do flags[#flags + 1] = "-D" .. util.shell_quote(define) end
  for _, link in ipairs(self.links or {}) do
    if link:match("%.so$") or link:match("%.a$") or link:match("%.dylib$") then
      flags[#flags + 1] = "-l:" .. link
    else
      flags[#flags + 1] = "-l" .. link
    end
  end
  local cflags = opt.configs and opt.configs.cflags
  if cflags and cflags ~= "" then flags[#flags + 1] = cflags end
  for name, snippet in pairs(snippets) do
    local key = tostring(name)
    if self._checks and self._checks[key] ~= nil then
      if not self._checks[key] then return false end
    else
      local source = includes .. snippet .. "\nint main(void) { return 0; }\n"
      local path = util.join(dir, (key:gsub("[^%w_]", "_")) .. ".c")
      util.write_file(path, source)
      local cmd = tc.cc .. " " .. util.shell_quote(path) .. " -o "
        .. util.shell_quote(path .. ".bin") .. " " .. table.concat(flags, " ")
      local ok = util.exec(cmd)
      self._checks = self._checks or {}
      self._checks[key] = ok and true or false
      if not ok then return false end
    end
  end
  return true
end

function Target:check_cxxsnippets(snippets, opt)
  return self:check_csnippets(snippets, opt)
end

function Target:has_cfuncs(func, opt)
  opt = opt or {}
  local includes = ""
  if opt.includes then
    local list = type(opt.includes) == "table" and opt.includes or { opt.includes }
    for _, inc in ipairs(list) do includes = includes .. "#include <" .. inc .. ">\n" end
  end
  return self:check_csnippets({ [opt.name or func] = includes .. "void probe(void) { " .. func .. "; }" },
    { configs = { cflags = opt.configs and opt.configs.cflags } })
end

function Target:has_cxxfuncs(func, opt) return self:has_cfuncs(func, opt) end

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

--- Expand a Xmake file pattern, honouring its "|" exclusions:
-- "src/*.c|test.c|impl/foo.c".
local function expand_pattern(project, pattern)
  local parts = {}
  for part in tostring(pattern):gmatch("[^|]+") do parts[#parts + 1] = part end
  if #parts == 0 then return {} end
  local main = table.remove(parts, 1)
  local matches = glob.expand(project.rootdir, main)
  if #parts == 0 then return matches end
  local kept = {}
  local function exclusion_matches(pattern_ex, file)
    if glob.match(pattern_ex, file) then return true end
    if not pattern_ex:find("/") then
      return util.basename(file) == pattern_ex or glob.match("*/" .. pattern_ex, file)
    end
    -- Xmake exclusions match the tail of the path as well
    -- ("libc/**.c|string/impl/**.c" excludes libc/string/impl/...).
    local position = file:find("/", 1, true)
    while position do
      if glob.match(pattern_ex, file:sub(position + 1)) then return true end
      position = file:find("/", position + 1, true)
    end
    return false
  end
  for _, file in ipairs(matches) do
    local excluded = false
    for _, pattern_ex in ipairs(parts) do
      if exclusion_matches(pattern_ex, file) then
        excluded = true
        break
      end
    end
    if not excluded then kept[#kept + 1] = file end
  end
  return kept
end

--- Expand file patterns, apply removals and compute defaults.
function Target:resolve(project)
  local seen = {}
  local files = {}
  -- Files produced by this target's generators do not exist yet at configure
  -- time: keep the literal path instead of dropping it as an empty glob.
  local generated = {}
  for _, generator in ipairs(self.generators or {}) do
    for _, output in ipairs(generator.outputs or {}) do generated[output] = true end
  end
  for _, pattern in ipairs(self.files) do
    local matches = expand_pattern(project, pattern)
    if #matches == 0 and generated[pattern] then matches = { pattern } end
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
