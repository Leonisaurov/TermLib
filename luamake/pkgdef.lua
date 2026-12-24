-- luamake: Xmake-style package definitions (subset).
--
-- A package definition is a Lua script:
--
--   package("foo")
--       set_homepage("...")
--       add_urls("https://.../foo-$(version).tar.gz")
--       add_versions("1.0.0", "<sha256>")
--       add_deps("bar >=1.0")
--       add_configs("shared", {default = false, type = "boolean"})
--       on_install(function (package)
--           os.cp("include", package:installdir())
--       end)
--   package_end()
--
-- This module evaluates that script in a sandboxed environment with a subset
-- of Xmake's package API, and runs on_install in a separate Lua process
-- (luamake/pkg_install_driver.lua) so a package script cannot corrupt the
-- build process and commands run with the extracted source as cwd.
--
-- What is native luamake here: fetching/caching, SHA-256 verification, safe
-- extraction, dependency resolution, install prefix and exported settings.
-- What is interoperability: on_install scripts that invoke cmake/make/
-- autoconf/meson (recorded in the install metadata).

local util = require("luamake.util")

local M = {}

local function append(list, ...)
  for _, value in ipairs({ ... }) do
    if type(value) == "table" then
      for _, sub in ipairs(value) do list[#list + 1] = sub end
    else
      list[#list + 1] = value
    end
  end
end

local function substitute(text, vars)
  return (tostring(text):gsub("%$%(([%w_]+)%)", function(name)
    return vars[name] ~= nil and tostring(vars[name]) or ("$(" .. name .. ")")
  end))
end
M.substitute = substitute

-- ---------------------------------------------------------------------------
-- definition + DSL proxy
-- ---------------------------------------------------------------------------

function M.new_definition(name)
  return {
    name = name,
    urls = {},
    ext_sources = {},
    versions = {},
    deps = {},
    configs = {},
    patches = {},
    exports = { includedirs = {}, linkdirs = {}, links = {}, defines = {},
      cflags = {}, cxxflags = {}, ldflags = {}, syslinks = {} },
    hooks = {},
  }
end

--- The object the DSL functions dispatch to while inside package() scope.
-- It reuses the project/target dispatch in project.lua.
function M.new_proxy(def)
  local proxy = { _is_package = true, _def = def }
  function proxy:set_description(text) def.description = text end
  function proxy:set_homepage(text) def.homepage = text end
  function proxy:set_license(text) def.license = text end
  function proxy:set_author(text) def.author = text end
  -- Xmake keeps the option table attached to its URL:
  -- add_urls(url, {version = function ...}) transforms $(version) for that
  -- URL only.
  local function add_urls(_, ...)
    local args = { ... }
    local i = 1
    while i <= #args do
      local item = args[i]
      if type(item) == "table" then
        def.urls[#def.urls + 1] = item
        i = i + 1
      elseif type(item) == "string" then
        local opt = args[i + 1]
        if type(opt) == "table" then
          local entry = { url = item }
          for key, value in pairs(opt) do entry[key] = value end
          def.urls[#def.urls + 1] = entry
          i = i + 2
        else
          def.urls[#def.urls + 1] = item
          i = i + 1
        end
      else
        i = i + 1
      end
    end
  end
  function proxy:add_urls(...) add_urls(proxy, ...) end
  function proxy:set_urls(...)
    def.urls = {}
    add_urls(proxy, ...)
  end
  function proxy:add_versions(version, hash)
    def.versions[tostring(version)] = hash and tostring(hash) or nil
  end
  -- add_extsources("apt::libxcb1-dev", "pkgconfig::xcb"): system alternatives
  -- to building the package. Only pkgconfig:: is acted on (the system package
  -- manager names a package LuaMake cannot query portably).
  function proxy:add_extsources(...)
    for _, item in ipairs({ ... }) do
      def.ext_sources[#def.ext_sources + 1] = tostring(item)
    end
  end
  function proxy:add_versionfiles() end
  function proxy:add_configs(name, opt) def.configs[name] = opt or {} end
  function proxy:add_deps(...)
    local args = { ... }
    local index = 1
    while index <= #args do
      local item = args[index]
      if type(item) == "table" and not item.name then
        -- Options of the preceding dependency: add_deps("x", {configs = ...})
        local previous = def.deps[#def.deps]
        if type(previous) == "string" then
          local name, constraint = previous:match("^(%S+)%s*(.*)$")
          def.deps[#def.deps] = {
            name = name,
            constraint = constraint ~= "" and constraint or nil,
            configs = item.configs,
            optional = item.optional,
          }
        end
      else
        def.deps[#def.deps + 1] = item
      end
      index = index + 1
    end
  end
  -- add_patches([version], patchfile, sha256): the patch is applied to the
  -- extracted source before on_install. Accepted in both Xmake forms.
  function proxy:add_patches(...)
    local args = { ... }
    local sha256
    if type(args[#args]) == "string" and args[#args]:match("^%x+$") and #args[#args] == 64 then
      sha256 = table.remove(args)
    end
    local version, file
    if #args >= 2 then
      version, file = tostring(args[1]), args[2]
    else
      file = args[1]
    end
    def.patches[#def.patches + 1] = {
      version = version,
      file = tostring(file),
      sha256 = sha256,
    }
  end
  function proxy:set_kind(kind, opt)
    def.kind = kind
    def.kind_options = opt or {}
  end
  function proxy:set_policy(name, value)
    def.policies = def.policies or {}
    def.policies[name] = value
  end
  function proxy:add_extsources() end
  function proxy:add_imports() end
  function proxy:add_requireconfs() end
  function proxy:add_frameworks() end
  function proxy:set_base() end
  local function last_function(...)
    local list = { ... }
    for index = #list, 1, -1 do
      if type(list[index]) == "function" then return list[index], list end
    end
    return nil, list
  end
  function proxy:on_load(...)
    local fn, list = last_function(...)
    def.hooks.load = fn
    def.hooks.load_filters = list
  end
  function proxy:on_check(...) def.hooks.check = last_function(...) end
  function proxy:on_fetch(...) def.hooks.fetch = last_function(...) end
  function proxy:on_install(...) def.hooks.install = last_function(...) end
  function proxy:on_test(...) def.hooks.test = last_function(...) end
  function proxy:on_uninstall(...) def.hooks.uninstall = last_function(...) end
  for _, field in ipairs({ "includedirs", "linkdirs", "links", "defines",
    "cflags", "cxxflags", "ldflags", "syslinks" }) do
    proxy["add_" .. field] = function(_, ...)
      append(def.exports[field], ...)
    end
  end
  return proxy
end

-- ---------------------------------------------------------------------------
-- sandbox environment for definition files
-- ---------------------------------------------------------------------------

local function platform_helpers()
  local toolchain = require("luamake.toolchain")
  return {
    is_plat = function(_, ...)
      local host = toolchain.os()
      for _, name in ipairs({ ... }) do
        if name == "osx" then name = "macosx" end
        if name == "cross" then name = "linux" end
        if name == host then return true end
      end
      return false
    end,
    is_host = function(_, ...)
      local host = toolchain.os()
      if select("#", ...) == 0 then return true end
      for _, name in ipairs({ ... }) do
        if name == "osx" then name = "macosx" end
        if name == host then return true end
      end
      return false
    end,
    is_arch = function(_, ...)
      local arch = toolchain.arch()
      for _, name in ipairs({ ... }) do if name == arch then return true end end
      return false
    end,
    is_mode = function(_, ...)
      local mode = os.getenv("LUAMAKE_MODE") or "release"
      for _, name in ipairs({ ... }) do if name == mode then return true end end
      return false
    end,
    is_subhost = function(_, name) return name == "linux" end,
    has_config = function() return false end,
    get_config = function() return nil end,
    format = function(_, fmt, ...) return string.format(fmt, ...) end,
  }
end

local function os_helpers()
  local osops = require("luamake.osops")
  local extra = {
    cp = function(src, dst) osops.cp(src, dst) end,
    mv = function(src, dst) osops.mv(src, dst) end,
    rm = function(path) osops.rm(path) end,
    tryrm = function(path) osops.tryrm(path) end,
    trycp = function(src, dst) return osops.trycp(src, dst) end,
    mkdir = function(path) util.mkdir_p(path) end,
    isfile = function(path) return util.is_file(path) end,
    is_file = function(path) return util.is_file(path) end,
    isdir = function(path) return util.is_dir(path) end,
    is_dir = function(path) return util.is_dir(path) end,
    files = function(pattern)
      local glob = require("luamake.glob")
      return glob.expand(".", pattern)
    end,
    dirs = function(pattern)
      local glob = require("luamake.glob")
      local out = util.exec_capture("find . -type d 2>/dev/null") or ""
      local dirs = {}
      for line in out:gmatch("[^\n]+") do
        local rel = util.relative(".", line)
        if rel ~= "." and glob.match(pattern, rel) then dirs[#dirs + 1] = rel end
      end
      table.sort(dirs)
      return dirs
    end,
    curdir = function() return (util.exec_capture("pwd") or "."):gsub("%s+$", "") end,
    tmpfile = function() return os.tmpname() end,
    execv = function(program, args)
      local cmd = util.shell_quote(program)
      for _, value in ipairs(args or {}) do cmd = cmd .. " " .. util.shell_quote(tostring(value)) end
      local ok = util.exec(cmd)
      if not ok then error("command failed: " .. cmd, 2) end
      return true
    end,
    iorunv = function(program, args)
      local cmd = util.shell_quote(program)
      for _, value in ipairs(args or {}) do cmd = cmd .. " " .. util.shell_quote(tostring(value)) end
      return (util.exec_capture(cmd) or ""):gsub("%s+$", "")
    end,
    raise = function(message) error(tostring(message), 2) end,
    host = function() return require("luamake.toolchain").os() end,
    arch = function() return require("luamake.toolchain").arch() end,
  }
  local osx = setmetatable(extra, { __index = os })
  return osx
end

local function io_helpers()
  local extra = {
    readfile = function(path) return util.read_file(path) end,
    writefile = function(path, data) util.write_file(path, data) end,
    replace = function(path, pattern, replacement, opt)
      local data = util.read_file(path)
      if not data then error("io.replace: cannot read " .. tostring(path), 2) end
      local result
      if opt and opt.plain then
        result = data:gsub(pattern:gsub("[%p]", "%%%0"), replacement)
      else
        result = data:gsub(pattern, replacement)
      end
      util.write_file(path, result)
    end,
    gsub = function(path, pattern, replacement)
      local data = util.read_file(path)
      if not data then error("io.gsub: cannot read " .. tostring(path), 2) end
      util.write_file(path, (data:gsub(pattern, replacement)))
    end,
    append = function(path, data)
      local current = util.read_file(path) or ""
      util.write_file(path, current .. data)
    end,
  }
  return setmetatable(extra, { __index = io })
end

local function sandbox_index(extra)
  return function(env, key)
    if extra[key] ~= nil then
      local value = extra[key]
      if type(value) == "function" then
        return function(...) return value(env, ...) end
      end
      return value
    end
    local std = _G[key]
    if std ~= nil then return std end
    if key == "catch" or key == "finally" then return function() end end
    if key == "try" then
      return function(block)
        local ok, err = pcall(block)
        if not ok then error(err, 0) end
      end
    end
    error("luamake package: xmake API '" .. tostring(key)
      .. "' is not supported by this pure-Lua build tool", 2)
  end
end

local function new_env(extra)
  return setmetatable({}, { __index = sandbox_index(extra) })
end
M.new_env = new_env

local function load_chunk(path, env)
  -- A package definition is a user script: executable by design, sandboxed.
  local chunk, err = require("luamake.evaluator").load_script(path, env)
  if not chunk then error(err, 0) end
  return chunk
end

--- Load a package definition file. Returns the definition table.
function M.load(path)
  local def, proxy
  local env = new_env(setmetatable({
    package = function(_, name)
      def = M.new_definition(tostring(name))
      proxy = M.new_proxy(def)
      return def
    end,
    package_end = function() end,
  }, { __index = platform_helpers() }))
  env.os = os_helpers()
  -- Xmake's warning print: stderr, never a build failure.
  env.wprint = function(...)
    local parts = {}
    for index = 1, select("#", ...) do parts[index] = tostring((select(index, ...))) end
    io.stderr:write(table.concat(parts), "\n")
  end
  -- Xmake definitions resolve patch paths with os.scriptdir().
  local scriptdir = util.dirname(path)
  env.os.scriptdir = function() return scriptdir end
  -- includes() inside a package definition loads helper files (boost ships
  -- its library list in libs.lua) in the same DSL environment.
  env.includes = function(...)
    for _, item in ipairs({ ... }) do
      local p = tostring(item)
      if not util.is_absolute(p) then p = util.join(scriptdir, p) end
      if util.is_dir(p) then p = util.join(p, "xmake.lua") end
      if not util.exists(p) then
        error("includes: cannot find " .. p, 0)
      end
      local chunk = load_chunk(p, env)
      local ok, err = pcall(chunk)
      if not ok then error(err, 0) end
    end
  end
  env.io = io_helpers()
  env.path = {
    join = util.join, directory = util.dirname, filename = util.basename,
    basename = util.basename, extension = util.extension,
    normalize = util.normalize,
    translate = function(p, sep) return (tostring(p):gsub("[/\\]", sep or "/")) end,
    absolute = util.absolute, relative = util.relative,
    is_absolute = util.is_absolute,
  }
  -- The definition body is executed against a proxy so the same DSL is shared
  -- with inline package() blocks in project scripts.
  local base_index = getmetatable(env).__index
  setmetatable(env, {
    __index = function(self, key)
      if proxy and proxy[key] ~= nil then
        local value = proxy[key]
        if type(value) == "function" then
          return function(...) return value(proxy, ...) end
        end
        return value
      end
      if key == "import" then
        return function(name)
          local module = M.import_module(name)
          if not module then
            error("luamake package: import('" .. tostring(name) .. "') is not supported", 2)
          end
          env[name:match("([^%.]+)$")] = module
          return module
        end
      end
      return base_index(self, key)
    end,
  })
  local chunk = load_chunk(path, env)
  local ok, err = pcall(chunk)
  if not ok then error("error loading package definition " .. path .. ": " .. tostring(err), 0) end
  if not def then error("package definition has no package() name: " .. path, 0) end
  def.path = path
  def.scriptdir = util.dirname(path)
  return def
end

-- ---------------------------------------------------------------------------
-- package object handed to on_install/on_fetch/on_test
-- ---------------------------------------------------------------------------

local function config_value(def, configs, name)
  if configs[name] ~= nil then return configs[name] end
  local spec = def.configs[name]
  if spec and spec.default ~= nil then return spec.default end
  return nil
end

-- Xmake package scripts treat package:version() as a version object with
-- comparison methods (sol2 calls version():ge("3.3")), while string methods
-- must keep working. The object forwards everything it does not define to
-- string, with the raw version as the string.
local version_methods = {}
local function version_compare(a, b)
  local semver = require("luamake.semver")
  a, b = tostring(a), tostring(b)
  if semver.valid(a) and semver.valid(b) then return semver.compare(a, b) end
  return a < b and -1 or (a > b and 1 or 0)
end
for method, test in pairs({
  ge = function(c) return c >= 0 end,
  gt = function(c) return c > 0 end,
  le = function(c) return c <= 0 end,
  lt = function(c) return c < 0 end,
  eq = function(c) return c == 0 end,
  ne = function(c) return c ~= 0 end,
}) do
  version_methods[method] = function(self, other)
    return test(version_compare(self.raw, tostring(other)))
  end
end
for _, field in ipairs({ "major", "minor", "patch" }) do
  version_methods[field] = function(self)
    local parsed = require("luamake.semver").parse(self.raw)
    return parsed and parsed[field] or nil
  end
end

function M.version_object(raw)
  raw = tostring(raw)
  return setmetatable({ raw = raw }, {
    __tostring = function(self) return self.raw end,
    __concat = function(a, b) return tostring(a) .. tostring(b) end,
    __index = function(self, key)
      local method = version_methods[key]
      if method then return method end
      local string_method = string[key]
      if type(string_method) == "function" then
        return function(_, ...) return string_method(self.raw, ...) end
      end
      return string_method
    end,
  })
end

function M.new_package(def, prefix, version, configs, opts)
  opts = opts or {}
  configs = configs or {}
  local pkg = {
    _def = def,
    _prefix = prefix,
    _version = version,
    _configs = configs,
    _opts = opts,
    _engines = {},
  }

  function pkg:name() return def.name end
  function pkg:version() return M.version_object(version) end
  function pkg:installdir(...)
    local dir = util.join(prefix, ...)
    -- Xmake package scripts copy into installdir("include") before it exists;
    -- ensuring the directory keeps os.cp's "copy into directory" semantics.
    util.mkdir_p(dir)
    return dir
  end
  function pkg:config(name)
    if name == nil then return configs end
    return config_value(def, configs, name)
  end
  function pkg:is_debug() return (opts.mode or "release") == "debug" end
  function pkg:debug() return pkg:is_debug() end
  function pkg:is_plat(name)
    local host = require("luamake.toolchain").os()
    if name == "osx" then name = "macosx" end
    return name == host
  end
  function pkg:is_arch(name)
    return name == require("luamake.toolchain").arch()
  end
  -- Toolchain queries from package recipes: LuaMake builds with the host
  -- cc/cxx, so only that family (and the shared binutils) is reported.
  function pkg:has_tool(kind, ...)
    local cc = tostring(opts.cc or os.getenv("CC") or "cc"):lower()
    local family = cc:find("clang", 1, true) and "clang" or "gcc"
    local tools = family == "clang"
      and { clang = true, clangxx = true, ["clang-cl"] = true }
      or { gcc = true, gxx = true }
    for _, name in ipairs({ "ld", "lld", "ar", "ranlib", "strip", "sh", "mm", "as", "nasm", "yasm" }) do
      tools[name] = true
    end
    for _, name in ipairs({ ... }) do
      if tools[tostring(name)] then return true end
    end
    return false
  end
  function pkg:is_mode(name) return name == (opts.mode or "release") end
  function pkg:is_cross() return false end
  function pkg:is_host() return true end
  function pkg:get(name)
    if name == "links" then return def.exports.links end
    if name == "syslinks" then return def.exports.syslinks end
    if name == "includedirs" then return def.exports.includedirs end
    if name == "linkdirs" then return def.exports.linkdirs end
    if name == "defines" then return def.exports.defines end
    return nil
  end
  function pkg:set() end
  function pkg:artifact() return prefix end
  function pkg:buildhash() return opts.buildhash or "" end
  function pkg:buildir() return opts.srcdir or "." end
  function pkg:sourcedir() return opts.srcdir or "." end
  function pkg:scriptdir() return def.scriptdir or "." end
  -- No git ref is tracked for the install driver: archive versions are the
  -- normal case, and recipes use this only to skip version-specific branches.
  function pkg:gitref() return nil end
  function pkg:dep(name)
    local dep = (opts.deps or {})[name]
    if not dep then error("package dependency not resolved: " .. tostring(name), 0) end
    return dep
  end
  function pkg:addenv(name, ...)
    -- Recorded for completeness: the install driver exports the prefix by
    -- scanning it, so an environment entry is informational only.
    def.exports.env = def.exports.env or {}
    local list = def.exports.env[name] or {}
    for _, value in ipairs({ ... }) do list[#list + 1] = tostring(value) end
    def.exports.env[name] = list
  end
  function pkg:_record_engine(name) pkg._engines[name] = true end
  -- Runtime package:add() used by on_load/on_install hooks (deps, links...).
  function pkg:add(kind, ...)
    pkg._added = pkg._added or {}
    local list = pkg._added[kind] or {}
    for _, item in ipairs({ ... }) do list[#list + 1] = item end
    pkg._added[kind] = list
  end
  function pkg:engines()
    local list = {}
    for name in pairs(pkg._engines) do list[#list + 1] = name end
    table.sort(list)
    return list
  end

  -- Verification helpers used by on_test: real compile/link probes.
  local function compile_probe(source, flags)
    local dir = util.join(prefix, ".probe")
    util.mkdir_p(dir)
    util.write_file(util.join(dir, "probe.c"), source)
    local cmd = "cd " .. util.shell_quote(dir) .. " && "
      .. (opts.cc or "cc") .. " probe.c -o probe " .. (flags or "") .. " >/dev/null 2>&1"
    return util.exec(cmd)
  end
  function pkg:has_cincludes(...)
    local source = ""
    for _, inc in ipairs({ ... }) do source = source .. "#include <" .. inc .. ">\n" end
    source = source .. "int main(void) { return 0; }\n"
    return compile_probe(source, " -I" .. util.shell_quote(util.join(prefix, "include")))
  end
  function pkg:has_cfuncs(fn, opt)
    opt = opt or {}
    local source = ""
    if opt.includes then
      local incs = type(opt.includes) == "table" and opt.includes or { opt.includes }
      for _, inc in ipairs(incs) do source = source .. "#include <" .. inc .. ">\n" end
    end
    source = source .. "int main(void) { " .. fn .. "; return 0; }\n"
    local flags = " -I" .. util.shell_quote(util.join(prefix, "include"))
      .. " -L" .. util.shell_quote(util.join(prefix, "lib"))
    for _, link in ipairs(def.exports.links or {}) do
      flags = flags .. " -l" .. link
    end
    return compile_probe(source, flags)
  end
  function pkg:has_cxxfuncs(fn, opt) return self:has_cfuncs(fn, opt) end
  function pkg:has_ctypes() return true end

  return pkg
end

-- ---------------------------------------------------------------------------
-- imported tool modules (interoperability helpers, recorded as such)
-- ---------------------------------------------------------------------------

local function execv(program, args)
  local cmd = util.shell_quote(program)
  for _, value in ipairs(args or {}) do cmd = cmd .. " " .. util.shell_quote(tostring(value)) end
  local ok = util.exec(cmd)
  if not ok then error("command failed: " .. cmd, 2) end
end

local tools = {}
tools["package.tools.cmake"] = {
  install = function(package, configs, opt)
    opt = opt or {}
    local prefix = package:installdir()
    local builddir = opt.builddir or "build"
    local args = { "-S", ".", "-B", builddir,
      "-DCMAKE_INSTALL_PREFIX=" .. prefix,
      "-DCMAKE_BUILD_TYPE=" .. (package:is_debug() and "Debug" or "Release"),
      "-DCMAKE_POSITION_INDEPENDENT_CODE=ON" }
    -- Dependencies installed earlier in the graph are findable by CMake:
    -- without this, find_package(nlohmann_json) only sees the system.
    local prefixes = {}
    for _, dep in pairs(package._opts and package._opts.deps or {}) do
      if dep.prefix then prefixes[#prefixes + 1] = dep.prefix end
    end
    if #prefixes > 0 then
      table.sort(prefixes)
      args[#args + 1] = "-DCMAKE_PREFIX_PATH=" .. table.concat(prefixes, ";")
    end
    for _, config in ipairs(configs or {}) do args[#args + 1] = config end
    execv("cmake", args)
    execv("cmake", { "--build", builddir, "--parallel" })
    execv("cmake", { "--install", builddir })
    package:_record_engine("cmake")
  end,
}
tools["package.tools.make"] = {
  install = function(package, args, opt)
    opt = opt or {}
    if not util.exec("make " .. table.concat(args or {}, " ")) then error("make failed", 2) end
    local install_args = opt.installargs or { "install", "PREFIX=" .. package:installdir() }
    if not util.exec("make " .. table.concat(install_args, " ")) then
      error("make install failed", 2)
    end
    package:_record_engine("make")
  end,
  build = function(package, args)
    if not util.exec("make " .. table.concat(args or {}, " ")) then error("make failed", 2) end
    package:_record_engine("make")
  end,
}
tools["package.tools.autoconf"] = {
  install = function(package, args, opt)
    opt = opt or {}
    if not util.exec("./configure --prefix=" .. util.shell_quote(package:installdir())
      .. " " .. table.concat(args or {}, " ")) then
      error("configure failed", 2)
    end
    if not util.exec("make -j" .. tostring(opt.jobs or 4)) then error("make failed", 2) end
    if not util.exec("make install") then error("make install failed", 2) end
    package:_record_engine("autoconf")
  end,
}
-- Interoperability: some package recipes delegate their own build to Xmake.
-- The host Xmake is an external tool (LUAMAKE_XMAKE or `xmake` in PATH) and
-- the delegation is recorded in the package metadata.
tools["package.tools.xmake"] = {
  install = function(package, configs, opt)
    opt = opt or {}
    local xmake = os.getenv("LUAMAKE_XMAKE") or "xmake"
    local prefix = package:installdir()
    -- -P . pins the project to the package source tree: without it Xmake can
    -- walk up to an enclosing project when the source lives inside one.
    local configure = { "f", "-c", "-y", "-P", "." }
    if type(configs) == "table" then
      local keys = {}
      for key in pairs(configs) do keys[#keys + 1] = key end
      table.sort(keys)
      for _, key in ipairs(keys) do
        local value = configs[key]
        if type(value) == "boolean" then value = value and "y" or "n" end
        configure[#configure + 1] = "--" .. tostring(key) .. "=" .. tostring(value)
      end
    end
    if opt.includedirs then
      configure[#configure + 1] = "--includedirs=" .. tostring(opt.includedirs)
    end
    local function run(args)
      local cmd = util.shell_quote(xmake)
      for _, value in ipairs(args) do cmd = cmd .. " " .. util.shell_quote(tostring(value)) end
      if not util.exec(cmd) then error("xmake failed: " .. cmd, 2) end
    end
    run(configure)
    run({ "build", "-y", "-P", "." })
    run({ "install", "-y", "-P", ".", "-o", prefix })
    package:_record_engine("xmake")
  end,
}

-- Boost's own build system, used by the boost recipe when cmake is off. It is
-- the upstream b2 tool, not an emulation of Xmake internals: bootstrap the
-- source tree, point it at the host C++ compiler and install headers and
-- static libraries into the package prefix. Optional compressors are disabled
-- (no dependency wiring here), which the recipe's default configs do not need.
-- Xmake's `import("b2.install")` returns the function itself, so this entry is
-- callable, not a table.
tools["b2.install"] = function(package, args, opt)
    opt = opt or {}
    local prefix = package:installdir()
    local cxx = os.getenv("CXX") or "g++"
    local toolset = cxx:find("clang", 1, true) and "clang" or "gcc"
    util.write_file("user-config.jam", string.format("using %s : : %s ;\n", toolset, cxx))
    if not util.exists("b2") and util.exists("bootstrap.sh") then
      if not util.exec("./bootstrap.sh --prefix=" .. util.shell_quote(prefix)
        .. " --without-icu") then
        error("boost bootstrap failed", 2)
      end
    end
    if not util.exists("b2") then error("b2 was not bootstrapped", 2) end
    local jobs = tostring(opt.jobs or 4)
    local argv = {
      "--prefix=" .. prefix,
      "--libdir=" .. prefix .. "/lib",
      "-d2", "-j" .. jobs, "--hash", "-q",
      "--layout=tagged-1.66",
      "--user-config=user-config.jam",
      "install",
      "threading=multi",
      "link=static",
      "variant=" .. (package:is_debug() and "debug" or "release"),
      "-sNO_ZLIB=1", "-sNO_BZIP2=1", "-sNO_LZMA=1", "-sNO_ZSTD=1",
    }
    if not util.exec("./b2 " .. table.concat(argv, " ")) then
      error("b2 install failed", 2)
    end
    package:_record_engine("b2")
end

-- The boost recipe's on_load adds one link name per configured library; the
-- installed prefix is scanned for its real libraries afterwards, so this shim
-- only has to keep the definition loadable.
tools["b2.load"] = function() end

tools["package.tools.meson"] = {
  install = function(package, args, opt)
    opt = opt or {}
    local builddir = opt.builddir or "build"
    execv("meson", { "setup", builddir, "--prefix", package:installdir() })
    execv("meson", { "compile", "-C", builddir })
    execv("meson", { "install", "-C", builddir })
    package:_record_engine("meson")
  end,
}

tools["detect.tools.find_python3"] = function()
  return util.trim(util.exec_capture("command -v python3") or "")
end

function M.import_module(name)
  return tools[name]
end

return M
