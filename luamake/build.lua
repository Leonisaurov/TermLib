-- luamake: build engine (second generation).
--
-- * per-file compile tasks, linked into the target DAG
-- * native C/C++ through gcc/clang with -MMD depfiles
-- * incremental by content hash (source + headers + flags + toolchain)
-- * bounded parallelism through real OS processes (io.popen), not coroutines
-- * Lua targets keep the original kinds: bundle, static/shared trees,
--   binary launchers, tests and phony targets.

local util = require("luamake.util")
local log = require("luamake.log")
local cache = require("luamake.cache")
local graph = require("luamake.graph")
local Scheduler = require("luamake.scheduler")
local toolchain = require("luamake.toolchain")
local rules = require("luamake.rules")

local M = {}

local ENGINE_REV = "3"

-- ---------------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------------

local function merged(project, target, field)
  local out = {}
  for _, value in ipairs(project[field] or {}) do out[#out + 1] = value end
  for _, value in ipairs(target[field] or {}) do out[#out + 1] = value end
  -- flags contributed by options attached with target:add_options()
  for _, name in ipairs(target.option_names or {}) do
    local option = project.option_map[name]
    if option and project:option_value(name) then
      for _, value in ipairs((option.flags and option.flags[field]) or {}) do
        out[#out + 1] = value
      end
    end
  end
  return out
end

local function quote(s) return util.shell_quote(s) end

--- Split a flag string into compiler arguments, honouring quotes:
--- "-Wall -DMSG=\"a b\"" -> { "-Wall", "-DMSG=\"a b\"" }.
local function split_words(value)
  local out, current, quote_char = {}, {}, nil
  for i = 1, #value do
    local c = value:sub(i, i)
    if quote_char then
      current[#current + 1] = c
      if c == quote_char then quote_char = nil end
    elseif c == '"' or c == "'" then
      quote_char = c
      current[#current + 1] = c
    elseif c == " " or c == "\t" then
      if #current > 0 then out[#out + 1] = table.concat(current); current = {} end
    else
      current[#current + 1] = c
    end
  end
  if #current > 0 then out[#out + 1] = table.concat(current) end
  return out
end
M.split_words = split_words

local function add_task(ctx, task)
  ctx.tasks[#ctx.tasks + 1] = task
  return #ctx.tasks
end

local function concat_lists(...)
  local out = {}
  for _, list in ipairs({ ... }) do
    for _, item in ipairs(list or {}) do out[#out + 1] = item end
  end
  return out
end

local function up_to_date(ctx, key, sig, outputs)
  if ctx.opts and ctx.opts.force then return false end
  local entry = ctx.cache:get(key)
  if not entry or entry.sig ~= sig then return false end
  local files = entry.outputs or outputs or {}
  for _, out in ipairs(files) do
    if not util.exists(ctx.project:path(out)) then return false end
    -- Optional content check: an artifact corrupted on disk (a PCM, say) is
    -- rebuilt instead of producing a confusing downstream compile error.
    if entry.digests and entry.digests[out] then
      local digest = cache.digest128(util.read_file(ctx.project:path(out)) or "")
      if digest ~= entry.digests[out] then return false end
    end
  end
  return true
end

local NATIVE_EXT = { c = "cc", cc = "cxx", cpp = "cxx", cxx = "cxx", s = "cc", asm = "cc",
  cppm = "cxx", ixx = "cxx", mpp = "cxx", mxx = "cxx", ccm = "cxx" }

local function source_language(file)
  return NATIVE_EXT[(util.extension(file) or ""):lower()]
end

-- ---------------------------------------------------------------------------
-- C++ modules (GCC subset)
-- ---------------------------------------------------------------------------

local MODULE_EXT = { cppm = true, ixx = true, mpp = true, mxx = true, ccm = true }

local module_probe_cache = {}

--- Probe the real C++ compiler: identity/version and which modules backend it
-- supports, using real compiles (never the executable name, never
-- -fmodules-ts alone: a binary named "g++" can be a Clang wrapper).
--   gcc backend:   -fmodules-ts -fsyntax-only on an interface unit
--   clang backend: --precompile to a PCM, then a consumer compiled against it
function M.modules_probe(cxx)
  cxx = cxx or os.getenv("CXX") or "g++"
  if module_probe_cache[cxx] then return module_probe_cache[cxx] end
  local dir = "build/.module-probe/" .. cache.hash(cxx)
  util.mkdir_p(dir)
  local source = util.join(dir, "probe.cppm")
  local consumer = util.join(dir, "use.cpp")
  local pcm = util.join(dir, "probe.pcm")
  local object = util.join(dir, "use.o")
  util.write_file(source, "export module luamake_probe;\nexport int luamake_probe_value() { return 1; }\n")
  util.write_file(consumer, "import luamake_probe;\nint main() { return luamake_probe_value() == 1 ? 0 : 1; }\n")
  local quoted = util.shell_quote(cxx)
  local version = util.trim(util.exec_capture(quoted .. " --version 2>&1") or "")
  version = version:match("^[^\n]*") or version
  -- GCC: a real BMI round trip, not just argument acceptance. The interface
  -- is compiled to an object (which writes gcm.cache/luamake_probe.gcm) and
  -- the consumer is compiled against it. The probe runs inside its own
  -- directory so the implicit gcm.cache never lands in the project root.
  local in_dir = "cd " .. util.shell_quote(dir) .. " && " .. quoted .. " -std=c++23 -fmodules-ts "
  local gcc_modules = util.exec(in_dir .. "-c probe.cppm -o probe.o >/dev/null 2>&1")
  if gcc_modules then
    gcc_modules = util.exec(in_dir .. "-c use.cpp -o use.o >/dev/null 2>&1")
  end
  local clang_modules = false
  if version:lower():find("clang", 1, true) then
    clang_modules = util.exec(quoted .. " -std=c++20 --precompile -x c++-module "
      .. util.shell_quote(source) .. " -o " .. util.shell_quote(pcm) .. " >/dev/null 2>&1")
    if clang_modules then
      clang_modules = util.exec(quoted .. " -std=c++20 -c "
        .. util.shell_quote(consumer) .. " -fmodule-file=luamake_probe="
        .. util.shell_quote(pcm) .. " -o " .. util.shell_quote(object) .. " >/dev/null 2>&1")
    end
  end
  for _, file in ipairs({ source, consumer, pcm, object }) do os.remove(file) end
  util.remove_all(util.join(dir, "gcm.cache"), dir)
  os.remove(util.join(dir, "probe.o"))
  os.remove(util.join(dir, "use.o"))
  local backend
  if gcc_modules then backend = "gcc" elseif clang_modules then backend = "clang" end
  local result = {
    compiler = cxx,
    version = version,
    gcc_modules = gcc_modules and true or false,
    clang_modules = clang_modules and true or false,
    clang = version:lower():find("clang", 1, true) ~= nil,
    backend = backend,
  }
  module_probe_cache[cxx] = result
  return result
end

--- "gcc", "clang" or nil: the modules backend the real compiler supports.
function M.modules_backend(cxx)
  return M.modules_probe(cxx).backend
end

--- True when the C++ compiler supports C++ modules through some backend.
function M.modules_supported(cxx)
  return M.modules_backend(cxx) ~= nil
end

--- Human-readable reason why C++ modules cannot be built, or nil when they can.
function M.modules_unavailable_reason(cxx)
  local probe = M.modules_probe(cxx)
  if probe.backend then return nil end
  if probe.clang then
    return probe.compiler .. " (" .. probe.version .. ") is Clang but the PCM "
      .. "probe failed (--precompile + -fmodule-file); Clang 16 or newer is required"
  end
  return probe.compiler .. " (" .. probe.version .. ") supports neither GCC "
    .. "-fmodules-ts nor the Clang PCM pipeline (real compiles failed)"
end

--- Module name declared by a source. Returns the name and whether it is an
-- interface unit ("export module foo;", also partitions "foo:part") or an
-- implementation unit ("module foo;").
local function scan_module_name(text)
  for raw in text:gmatch("[^\n]+") do
    local line = raw:gsub("//.*$", "")
    local exported = line:match("^%s*export%s+module%s+([%w_%.:]+)")
    if exported then return exported, true end
    local plain = line:match("^%s*module%s+([%w_%.:]+)")
    if plain then return plain, false end
  end
  return nil
end

--- Names imported by a source ("import foo;" / "import foo:part;").
-- A partition import (":part") is qualified with the owner module name.
-- Header units ("import <vector>;", "import \"x.h\";") are ignored.
local function scan_module_imports(text, owner)
  local list, seen = {}, {}
  for raw in text:gmatch("[^\n]+") do
    local line = raw:gsub("//.*$", "")
    local name = line:match("^%s*export%s+import%s+([:%w_.]+)%s*[;{]")
      or line:match("^%s*import%s+([:%w_.]+)%s*[;{]")
    if name then
      if name:sub(1, 1) == ":" and owner then name = owner .. name end
      if not seen[name] then
        seen[name] = true
        list[#list + 1] = name
      end
    end
  end
  return list
end

local function native_sources(target)
  local out = {}
  for _, file in ipairs(target.files) do
    if source_language(file) then out[#out + 1] = file end
  end
  return out
end

local function is_native(target)
  return #native_sources(target) > 0
end
M.is_native = is_native

local function dependencies_closure(project, target)
  local seen, out = {}, {}
  local function visit(t)
    for _, dep_name in ipairs(t.deps) do
      if not seen[dep_name] then
        seen[dep_name] = true
        local dep = project.target_map[dep_name]
        visit(dep)
        out[#out + 1] = dep
      end
    end
  end
  visit(target)
  return out
end

-- ---------------------------------------------------------------------------
-- native toolchain flags
-- ---------------------------------------------------------------------------

local function mode_flags(project)
  if project:mode() == "debug" then return { "-g", "-O0" } end
  return { "-O2", "-DNDEBUG" }
end

local WARNING_FLAGS = {
  all = "-Wall", extra = "-Wextra", error = "-Werror", pedantic = "-pedantic",
  shadow = "-Wshadow", undef = "-Wundef", deprecated = "-Wdeprecated",
  unused = "-Wunused", everything = "-Weverything", none = "-w",
}

local OPTIMIZE_FLAGS = {
  none = "-O0", debug = "-O0", fast = "-O1", faster = "-O2", fastest = "-O3",
  smallest = "-Os", aggressive = "-Ofast", lto = "-flto",
}

local function warning_flags(list)
  local out = {}
  for _, warning in ipairs(list or {}) do
    if warning == "allextra" then
      out[#out + 1] = "-Wall"
      out[#out + 1] = "-Wextra"
    elseif warning:match("^%-") then out[#out + 1] = warning
    elseif WARNING_FLAGS[warning] then out[#out + 1] = WARNING_FLAGS[warning]
    else out[#out + 1] = "-W" .. warning end
  end
  return out
end

local function symbol_flags(list)
  local out = {}
  for _, symbol in ipairs(list or {}) do
    if symbol == "debug" then out[#out + 1] = "-g"
    elseif symbol == "hidden" then out[#out + 1] = "-fvisibility=hidden"
    elseif symbol:match("^%-") then out[#out + 1] = symbol end
  end
  return out
end

-- Standards the reference Xmake actually forwards to the compiler. Unknown
-- names (a project asking for "gnu15", say) are ignored by Xmake, so passing
-- them through would make luamake stricter than the reference and break a
-- build Xmake accepts.
local C_STANDARDS = {
  c89 = true, c90 = true, c99 = true, c11 = true, c17 = true, c23 = true, c2x = true,
  gnu89 = true, gnu90 = true, gnu99 = true, gnu11 = true, gnu17 = true,
  gnu23 = true, gnu2x = true,
}
local CXX_STANDARDS = {
  ["c++98"] = true, ["c++03"] = true, ["c++11"] = true, ["c++14"] = true,
  ["c++17"] = true, ["c++20"] = true, ["c++23"] = true, ["c++26"] = true,
  ["c++2a"] = true, ["c++2b"] = true,
  ["gnu++98"] = true, ["gnu++11"] = true, ["gnu++14"] = true, ["gnu++17"] = true,
  ["gnu++20"] = true, ["gnu++23"] = true, ["gnu++26"] = true,
  ["gnu++2a"] = true, ["gnu++2b"] = true,
}

local function language_flag(project, target, lang)
  local std
  for _, l in ipairs(project.languages) do std = l end
  for _, l in ipairs(target.languages) do std = l end
  if not std then return nil end
  if lang == "cc" and C_STANDARDS[std] then return "-std=" .. std end
  if lang == "cxx" and CXX_STANDARDS[std] then return "-std=" .. std end
  return nil
end

local FPMODEL_FLAGS = { fast = "-ffast-math", strict = "-fno-fast-math" }

local function compile_flags(ctx, target, lang)
  local project = ctx.project
  ctx._compile_flags = ctx._compile_flags or {}
  local cache_key = tostring(target.name) .. "\0" .. tostring(lang)
  local cached = ctx._compile_flags[cache_key]
  if cached then return cached end
  local flags = {}
  for _, f in ipairs(mode_flags(project)) do flags[#flags + 1] = f end
  local optimize = target.optimize or project.optimize
  if optimize and OPTIMIZE_FLAGS[optimize] then
    flags[#flags + 1] = OPTIMIZE_FLAGS[optimize]
  end
  if target.fpmodels and FPMODEL_FLAGS[target.fpmodels] then
    flags[#flags + 1] = FPMODEL_FLAGS[target.fpmodels]
  end
  for _, encoding in ipairs(target.encodings or {}) do
    local upper = tostring(encoding):upper()
    flags[#flags + 1] = "-finput-charset=" .. upper
    flags[#flags + 1] = "-fexec-charset=" .. upper
  end
  if target.exceptions == "none" then
    flags[#flags + 1] = "-fno-exceptions"
  elseif target.exceptions == "cxx" or target.exceptions == "all" then
    flags[#flags + 1] = "-fexceptions"
  end
  for _, f in ipairs(warning_flags(project.warnings)) do flags[#flags + 1] = f end
  for _, f in ipairs(warning_flags(target.warnings)) do flags[#flags + 1] = f end
  for _, f in ipairs(symbol_flags(project.symbols)) do flags[#flags + 1] = f end
  for _, f in ipairs(symbol_flags(target.symbols)) do flags[#flags + 1] = f end
  local std = language_flag(project, target, lang)
  if std then flags[#flags + 1] = std end
  for _, f in ipairs(merged(project, target, lang == "cxx" and "cxxflags" or "cflags")) do
    for _, word in ipairs(split_words(tostring(f))) do flags[#flags + 1] = word end
  end
  -- generated flags are quoted so spaces and quotes survive the shell
  for _, d in ipairs(merged(project, target, "defines")) do
    flags[#flags + 1] = quote("-D" .. d)
  end
  for _, dir in ipairs(merged(project, target, "includedirs")) do
    flags[#flags + 1] = quote("-I" .. dir)
  end
  -- public flags from dependency targets (Xmake exports only values marked
  -- {public = true}; private target flags must not leak into dependents)
  for _, dep in ipairs(dependencies_closure(project, target)) do
    for _, d in ipairs(dep.public_defines or {}) do flags[#flags + 1] = quote("-D" .. d) end
    for _, dir in ipairs(dep.public_includedirs or {}) do flags[#flags + 1] = quote("-I" .. dir) end
  end
  ctx._compile_flags[cache_key] = flags
  return flags
end

local function resolve_toolchain(ctx, target)
  if not ctx.toolchains[target.name] then
    ctx.toolchains[target.name] = toolchain.resolve(ctx.project, target)
  end
  return ctx.toolchains[target.name]
end

local function object_path(target, source)
  return target:objectfile(source)
end

local function native_output(target)
  local dir = target:outputdir() or "build/lib"
  local base = target.basename or target.name
  local prefix = target.prefixname
  if prefix == nil then prefix = target.kind == "binary" and "" or "lib" end
  local suffix = target.suffixname or ""
  if target.kind == "static" then return dir .. "/" .. prefix .. base .. suffix .. ".a" end
  if target.kind == "shared" then return dir .. "/" .. prefix .. base .. suffix .. ".so" end
  return target:output_file()
end
M.native_output = native_output

-- Forward declarations: the portable identity helpers are defined below (they
-- depend on the compiler probes), but the compile command needs them here.
local project_abs_root, supports_prefix_map

local function object_argv(ctx, target, source, obj, lang, module_files)
  local tc = resolve_toolchain(ctx, target)
  local parts = { lang == "cxx" and tc.cxx or tc.cc, "-c", quote(source), "-o", quote(obj) }
  parts[#parts + 1] = "-MMD"
  parts[#parts + 1] = "-MF"
  parts[#parts + 1] = quote(obj .. ".d")
  if target.kind == "shared" then parts[#parts + 1] = tc.pic end
  if lang == "cxx" and ctx.modules_enabled and ctx.modules_enabled[target.name] then
    if (ctx.modules_backend or {})[target.name] == "gcc" then parts[#parts + 1] = "-fmodules-ts" end
    -- Clang: every imported module (transitively) needs its PCM on the command
    -- line, partitions included.
    for _, item in ipairs(module_files or {}) do
      parts[#parts + 1] = quote("-fmodule-file=" .. item.name .. "=" .. item.path)
    end
  end
  for _, flag in ipairs(compile_flags(ctx, target, lang)) do
    parts[#parts + 1] = flag
  end
  -- Portable identity: strip the checkout path from DWARF comp_dir and
  -- __FILE__ so the object bytes do not depend on where the tree lives.
  if ctx.portable_key then
    local command = lang == "cxx" and tc.cxx or tc.cc
    if supports_prefix_map(ctx, command) then
      parts[#parts + 1] = quote("-ffile-prefix-map=" .. project_abs_root(ctx) .. "=.")
    end
  end
  return parts
end

local function command_line(ctx, parts)
  local joined = table.concat(parts, " ")
  local threshold = (ctx.opts and ctx.opts.response_threshold) or 60000
  if #joined <= threshold then return joined end
  -- Too long for the shell/ARG_MAX: write a GCC-style response file with the
  -- arguments only (the program name stays outside). The tokens keep their
  -- shell quoting; GCC/ar parse quotes in @files.
  local rel = "build/.resp/" .. cache.hash(joined) .. ".rsp"
  local path = ctx.project:path(rel)
  util.mkdir_p(util.dirname(path))
  util.write_file(path, table.concat(parts, " ", 2))
  -- The @ path is relative to the project root: commands run after cd there.
  return parts[1] .. " @" .. quote(rel)
end

local function object_command(ctx, target, source, obj, lang, module_files)
  return "cd " .. quote(ctx.project.rootdir) .. " && "
    .. command_line(ctx, object_argv(ctx, target, source, obj, lang, module_files))
end

local function link_flag(link)
  link = tostring(link)
  -- Xmake passes an exact file name when a link already looks like a library
  -- file: "libfoo.so" becomes -l:libfoo.so (the linker searches the exact
  -- name), while a plain name stays -lfoo. Verified against Xmake 3.1.3.
  if link:match("%.so$") or link:match("%.a$") or link:match("%.dylib$") then
    return "-l:" .. link
  end
  return "-l" .. link
end

local function link_flags(project, target)
  local flags = {}
  for _, f in ipairs(merged(project, target, "ldflags")) do
    for _, word in ipairs(split_words(tostring(f))) do flags[#flags + 1] = word end
  end
  for _, dir in ipairs(merged(project, target, "linkdirs")) do flags[#flags + 1] = quote("-L" .. dir) end
  for _, dir in ipairs(merged(project, target, "rpathdirs")) do
    flags[#flags + 1] = quote("-Wl,-rpath," .. dir)
  end
  -- A link that names one of the target's dependency targets is already
  -- passed as a full library path by link_command; repeating it as -lname can
  -- fail when the dependency lives in a different output directory.
  local dep_names = {}
  for _, dep in ipairs(dependencies_closure(project, target)) do dep_names[dep.name] = true end
  for _, link in ipairs(merged(project, target, "links")) do
    if not dep_names[link] then flags[#flags + 1] = quote(link_flag(link)) end
  end
  -- public link settings exported by dependency targets
  for _, dep in ipairs(dependencies_closure(project, target)) do
    for _, dir in ipairs(dep.public_linkdirs or {}) do flags[#flags + 1] = quote("-L" .. dir) end
    for _, link in ipairs(dep.public_links or {}) do flags[#flags + 1] = quote(link_flag(link)) end
  end
  return flags
end

local function link_command(ctx, target, objects, has_cxx)
  local tc = resolve_toolchain(ctx, target)
  local out = native_output(target)
  -- unique objects (rules may register an object that is already planned)
  local unique, seen = {}, {}
  for _, obj in ipairs(objects) do
    if not seen[obj] then
      seen[obj] = true
      unique[#unique + 1] = obj
    end
  end
  for _, obj in ipairs(target.extra_objects or {}) do
    if not seen[obj] then
      seen[obj] = true
      unique[#unique + 1] = obj
    end
  end
  objects = unique
  local parts
  if target.kind == "static" then
    parts = { tc.ar, "rcs", quote(out) }
    for _, obj in ipairs(objects) do parts[#parts + 1] = quote(obj) end
  else
    parts = { has_cxx and tc.cxx or tc.cc }
    if target.kind == "shared" then parts[#parts + 1] = "-shared" end
    parts[#parts + 1] = "-o"
    parts[#parts + 1] = quote(out)
    for _, obj in ipairs(objects) do parts[#parts + 1] = quote(obj) end
    -- dependent native libraries, deepest dependency last (static link order:
    -- a library that uses another must appear before it)
    local deps = dependencies_closure(ctx.project, target)
    for i = #deps, 1, -1 do
      local dep = deps[i]
      if is_native(dep) and (dep.kind == "static" or dep.kind == "shared") then
        parts[#parts + 1] = quote(native_output(dep))
      end
    end
    for _, flag in ipairs(link_flags(ctx.project, target)) do parts[#parts + 1] = flag end
    if target.strip then parts[#parts + 1] = "-s" end
  end
  return "cd " .. quote(ctx.project.rootdir) .. " && " .. command_line(ctx, parts)
end

-- ---------------------------------------------------------------------------
-- signatures / depfiles
-- ---------------------------------------------------------------------------

--- Parse a Makefile-style depfile into a list of dependencies. Make escaping
-- is undone (`\ ` -> space, `\#` -> #, `$$` -> $): a header path with a space
-- must hash as one path, not as two fragments.
function M.parse_depfile(text)
  text = tostring(text or ""):gsub("\\\r?\n", " ")
  local _, deps = text:match("^([^:]+):(.*)$")
  local out = {}
  if not deps then return out end
  local current = {}
  local index = 1
  local length = #deps
  -- Jump between special bytes (escape, `$`, whitespace) instead of calling
  -- string.sub once per character: a depfile with thousands of headers parsed
  -- in one find per token instead of quadratic byte-by-byte slicing.
  while index <= length do
    local special = deps:find("[\\%s$]", index)
    if not special then
      current[#current + 1] = deps:sub(index)
      break
    end
    if special > index then current[#current + 1] = deps:sub(index, special - 1) end
    local char = deps:sub(special, special)
    if char == "\\" then
      if special < length then
        current[#current + 1] = deps:sub(special + 1, special + 1)
        index = special + 2
      else
        current[#current + 1] = "\\"
        index = special + 1
      end
    elseif char == "$" then
      if deps:sub(special + 1, special + 1) == "$" then
        current[#current + 1] = "$"
        index = special + 2
      else
        current[#current + 1] = "$"
        index = special + 1
      end
    else
      if #current > 0 then
        out[#out + 1] = table.concat(current)
        current = {}
      end
      index = special + 1
    end
  end
  if #current > 0 then out[#out + 1] = table.concat(current) end
  return out
end

-- Toolchain probes are cached in `.luamake/toolchain.lua`, keyed by the
-- compiler command and a cheap stat fingerprint (size+mtime of the resolved
-- binary, following symlinks). A no-op build therefore runs no compiler at
-- all, while upgrading or replacing a compiler still invalidates the probes
-- and all dependent signatures.
local function probe_cache(ctx)
  if ctx._probe_values then return ctx._probe_values end
  local values = {}
  local text = util.read_file(ctx.project:path(".luamake/toolchain.lua"))
  if text then
    local ok, data = pcall(require("luamake.evaluator").load_data, text, "@toolchain")
    if ok and type(data) == "table" then values = data end
  end
  ctx._probe_values = values
  return values
end

local function probe_fingerprint(ctx, command)
  ctx._probe_fingerprints = ctx._probe_fingerprints or {}
  local cached = ctx._probe_fingerprints[command]
  if cached then return cached end
  local out = util.exec_capture("p=$(command -v " .. util.shell_quote(command)
    .. " 2>/dev/null); [ -n \"$p\" ] || p=" .. util.shell_quote(command)
    .. "; s=$(stat -Lc '%s:%y' \"$p\" 2>/dev/null || stat -Lf '%z:%Fm' \"$p\" 2>/dev/null)"
    .. "; printf '%s\n%s' \"$p\" \"$s\"")
  local path, stat = tostring(out or ""):match("^([^\n]*)\n?([^\n]*)$")
  path = path or command
  stat = stat or ""
  ctx._probe_paths = ctx._probe_paths or {}
  ctx._probe_paths[command] = path
  -- A shell wrapper can derive its version from external files; always
  -- probe it. Real compiler binaries are stable and cached by stat.
  local dynamic = false
  local f = io.open(path, "rb")
  if f then
    local head = f:read(2)
    f:close()
    dynamic = head == "#!"
  end
  local fingerprint = command .. "|" .. path .. "|" .. stat .. (dynamic and "|dynamic" or "")
  ctx._probe_fingerprints[command] = fingerprint
  return fingerprint
end

--- Cached toolchain probe of one kind (version/target/name/prefix_map).
local function cached_probe(ctx, command, kind, compute)
  local key = kind .. "\0" .. command
  local values = probe_cache(ctx)
  local entry = values[key]
  local fingerprint = probe_fingerprint(ctx, command)
  local dynamic = fingerprint:match("|dynamic$") ~= nil
  if not dynamic and type(entry) == "table" and entry.fp == fingerprint and entry.value ~= nil then
    return entry.value
  end
  local value = compute()
  values[key] = { fp = fingerprint, value = value }
  ctx._probe_dirty = true
  return value
end

local function save_probe_cache(ctx)
  if not ctx._probe_dirty then return end
  local values = ctx._probe_values or {}
  local keys = {}
  for key in pairs(values) do keys[#keys + 1] = key end
  table.sort(keys)
  local lines = { "return {" }
  for _, key in ipairs(keys) do
    local entry = values[key]
    if type(entry) == "table" and entry.value ~= nil then
      local kind = type(entry.value)
      local rendered = kind == "boolean" and (entry.value and "true" or "false")
        or string.format("%q", tostring(entry.value))
      lines[#lines + 1] = string.format("  [%q] = { fp = %q, value = %s },",
        key, tostring(entry.fp or ""), rendered)
    end
  end
  lines[#lines + 1] = "}"
  util.write_file_atomic_if_changed(ctx.project:path(".luamake/toolchain.lua"),
    table.concat(lines, "\n") .. "\n")
  ctx._probe_dirty = false
end

--- First line of `<compiler> --version`, cached per build and across builds.
local function compiler_version_line(ctx, command)
  ctx.compiler_version_lines = ctx.compiler_version_lines or {}
  local cached = ctx.compiler_version_lines[command]
  if cached ~= nil then return cached end
  cached = cached_probe(ctx, command, "version", function()
    local output = util.exec_capture(util.shell_quote(command) .. " --version 2>/dev/null") or ""
    return output:match("^[^\n]*") or ""
  end)
  ctx.compiler_version_lines[command] = cached
  return cached
end

--- First line of `<compiler> --version`, hashed once per build. The compiler
-- path alone does not change when the toolchain is upgraded in place, so the
-- identity goes into every compile signature.
local function compiler_version(ctx, command)
  ctx.compiler_versions = ctx.compiler_versions or {}
  local cached = ctx.compiler_versions[command]
  if cached then return cached end
  cached = cache.hash(compiler_version_line(ctx, command))
  ctx.compiler_versions[command] = cached
  return cached
end

-- ---------------------------------------------------------------------------
-- portable identity (--objcache-portable)
-- ---------------------------------------------------------------------------
-- A portable key drops only information that is proven not to change the
-- object bytes:
--   * paths under the project root become P/<relative> (the compiler runs
--     from the root, so it is the same file in every checkout);
--   * absolute project paths inside flags and environment values are
--     rewritten the same way;
--   * the compiler is identified by family, version and target triple
--     instead of its absolute path;
--   * with -g, -ffile-prefix-map=<root>=. is passed to the compiler (when it
--     supports it) so DWARF comp_dir and __FILE__ do not embed the checkout
--     path, and the working directory leaves the key.
-- System and home paths stay absolute: two machines with different system
-- headers must not share an artifact, and prefix normalization alone never
-- authorizes a hit (the exact identity still includes every content digest).

local function pattern_escape(text)
  return (tostring(text):gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end

function project_abs_root(ctx)
  ctx.project_abs_root = ctx.project_abs_root or util.absolute(ctx.project.rootdir)
  return ctx.project_abs_root
end

local function portable_path(ctx, path)
  path = util.normalize(path)
  if not util.is_absolute(path) then return "P/" .. path end
  local rel = util.relative(project_abs_root(ctx), path)
  if rel == ".." or rel:match("^%.%./") then return path end
  return "P/" .. rel
end

local function portable_text(ctx, text)
  local escaped = pattern_escape(project_abs_root(ctx))
  text = tostring(text):gsub(escaped .. "/", "")
  return (text:gsub(escaped, "."))
end

local function compiler_family(ctx, command)
  local family = compiler_version_line(ctx, command):match("^(%a+)")
  return (family or util.basename(command)):lower()
end

local function compiler_target(ctx, command)
  ctx.compiler_targets = ctx.compiler_targets or {}
  local cached = ctx.compiler_targets[command]
  if cached then return cached end
  cached = cached_probe(ctx, command, "target", function()
    local value = util.trim(util.exec_capture(util.shell_quote(command) .. " -dumpmachine 2>/dev/null") or "")
    if value == "" then value = "unknown" end
    return value
  end)
  ctx.compiler_targets[command] = cached
  return cached
end

--- Basename of the resolved compiler. `cc` is normally a symlink to `gcc`,
-- so equivalent installations agree, while a wrapper script keeps its own
-- name and never shares artifacts with the compiler it wraps.
local function compiler_name(ctx, command)
  ctx.compiler_names = ctx.compiler_names or {}
  local cached = ctx.compiler_names[command]
  if cached then return cached end
  cached = cached_probe(ctx, command, "name", function()
    local resolved = util.trim(util.exec_capture("readlink -f " .. util.shell_quote(command)
      .. " 2>/dev/null") or "")
    if resolved == "" then resolved = command end
    return util.basename(resolved)
  end)
  ctx.compiler_names[command] = cached
  return cached
end

--- True when the compiler accepts -ffile-prefix-map (GCC >= 8, Clang >= 10).
-- Probed once per compiler with a real compile; the result is deterministic
-- for a given toolchain, so it can be part of the identity.
function supports_prefix_map(ctx, command)
  ctx.prefix_maps = ctx.prefix_maps or {}
  local cached = ctx.prefix_maps[command]
  if cached ~= nil then return cached end
  cached = cached_probe(ctx, command, "prefix_map", function()
    return util.exec("printf 'int x;\\n' | " .. util.shell_quote(command)
      .. " -ffile-prefix-map=/x=. -c -x c -o /dev/null - >/dev/null 2>&1")
  end)
  ctx.prefix_maps[command] = cached
  return cached
end

local function source_flags_text(ctx, target, lang)
  ctx._source_flags = ctx._source_flags or {}
  local key = tostring(target.name) .. "\0" .. tostring(lang)
  local cached = ctx._source_flags[key]
  if cached then return cached end
  local tc = resolve_toolchain(ctx, target)
  local command = lang == "cxx" and tc.cxx or tc.cc
  local portable = ctx.portable_key
  local parts = {
    "engine=" .. ENGINE_REV,
    "kind=" .. tostring(target.kind),
    "mode=" .. ctx.project:mode(),
  }
  if portable then
    parts[#parts + 1] = "ccfamily=" .. compiler_family(ctx, command)
    parts[#parts + 1] = "ccname=" .. compiler_name(ctx, command)
    parts[#parts + 1] = "cctarget=" .. compiler_target(ctx, command)
    parts[#parts + 1] = "prefixmap=" .. (supports_prefix_map(ctx, command) and "1" or "0")
  else
    parts[#parts + 1] = "cc=" .. command
  end
  parts[#parts + 1] = "ccver=" .. compiler_version(ctx, command)
  local debug = false
  for _, flag in ipairs(compile_flags(ctx, target, lang)) do
    parts[#parts + 1] = "flag=" .. (portable and portable_text(ctx, flag) or flag)
    if tostring(flag):match("^%-g") then debug = true end
  end
  -- Environment that changes the preprocessor result or the object bytes.
  for _, name in ipairs({ "CPATH", "C_INCLUDE_PATH", "CPLUS_INCLUDE_PATH",
    "OBJC_INCLUDE_PATH", "GCC_EXEC_PREFIX", "COMPILER_PATH", "SOURCE_DATE_EPOCH",
    "MACOSX_DEPLOYMENT_TARGET", "SDKROOT" }) do
    local value = os.getenv(name)
    if value then
      parts[#parts + 1] = "env=" .. name .. ":" .. (portable and portable_text(ctx, value) or value)
    end
  end
  -- Debug info embeds the compilation directory (DWARF comp_dir) and __FILE__
  -- may resolve to it: a shared cache must not reuse such an object across
  -- checkouts. Release objects do not embed the directory. Portable mode
  -- passes -ffile-prefix-map=<root>=. instead (object_argv), so the directory
  -- no longer reaches the object.
  if debug and not (portable and supports_prefix_map(ctx, command)) then
    parts[#parts + 1] = "cwd=" .. util.absolute(ctx.project.rootdir)
  end
  if lang == "cxx" and ctx.modules_enabled and ctx.modules_enabled[target.name] then
    parts[#parts + 1] = "modules=1"
    -- Coarse but correct invalidation: every C++ unit is re-signed when any
    -- module interface of the target changes.
    for _, hash in ipairs(ctx.module_hashes and ctx.module_hashes[target.name] or {}) do
      parts[#parts + 1] = "module=" .. hash
    end
  end
  local text = table.concat(parts, "\n")
  ctx._source_flags[key] = text
  return text
end

-- Per-file content hashes and digests, computed from one read and one pass.
-- A source's 32-bit signature hash and 128-bit object-cache digest used to be
-- computed by separate reads/passes (five lanes per file); now a file shared
-- by many translation units is read and hashed once per build.
local function file_material(ctx, path)
  ctx._file_material = ctx._file_material or {}
  local cached = ctx._file_material[path]
  if cached then return cached end
  local data = util.read_file(ctx.project:path(path))
  local entry
  if not data then
    entry = { hash = cache.hash(""), digest = "<missing>" }
  else
    local h, d = cache.hashes(data)
    entry = { hash = h, digest = d }
    if ctx.objcache and ctx.objcache.verify == "sha256" then
      entry.sha256 = require("luamake.sha256").sha256(data)
    end
  end
  ctx._file_material[path] = entry
  return entry
end

-- Stable signature: source content + flags, no header information. Used for
-- link decisions and dependent-target invalidation.
local function source_content_signature(ctx, target, source, lang)
  local base = source_flags_text(ctx, target, lang)
  local material = base .. "\nsource=" .. source
    .. "\ncontent=" .. file_material(ctx, source).hash
  return cache.hash(material)
end

-- Content digest of one input for the object-cache identity. The default
-- mode uses a 128-bit rolling digest (four 32-bit lanes, an optimization
-- hash, not cryptographic); the cryptographic mode uses SHA-256. Digests are
-- memoized per build so a header shared by many translation units is read
-- and hashed once.
local function content_digest(ctx, path)
  local entry = file_material(ctx, path)
  if entry.sha256 then return entry.sha256 end
  return entry.digest
end

-- Header closure of a compile: the dependency list of the previous depfile.
local function depfile_deps(ctx, obj)
  local depfile = util.read_file(ctx.project:path(obj .. ".d"))
  if not depfile then return {} end
  return M.parse_depfile(depfile)
end

-- Full compile identity material: flags, compiler identity, source content
-- and the header closure. Also the input of the incremental signature.
local function source_material(ctx, target, source, lang, deps)
  local parts = { source_flags_text(ctx, target, lang) }
  parts[#parts + 1] = "source=" .. (ctx.portable_key and portable_path(ctx, source) or source)
  parts[#parts + 1] = "content=" .. content_digest(ctx, source)
  deps = deps or {}
  table.sort(deps)
  for _, dep in ipairs(deps) do
    local token = ctx.portable_key and portable_path(ctx, dep) or dep
    parts[#parts + 1] = "dep=" .. token .. ":" .. content_digest(ctx, dep)
  end
  return parts
end

-- Material that is available without any previous depfile: it only selects
-- object-cache candidates, never authorizes a reuse by itself.
local function source_approx_material(ctx, target, source, lang)
  local parts = { source_flags_text(ctx, target, lang) }
  parts[#parts + 1] = "source=" .. (ctx.portable_key and portable_path(ctx, source) or source)
  parts[#parts + 1] = "content=" .. content_digest(ctx, source)
  return parts
end

-- Compile signature: content signature + headers from the previous depfile.
local function source_signature(ctx, target, source, lang, obj)
  return cache.hash(table.concat(source_material(ctx, target, source, lang, depfile_deps(ctx, obj)), "\n"))
end

-- Exact header closure from the compiler itself: -M lists every header the
-- current source really includes, with the real include search order and
-- conditionals. Used before any cache reuse, so a stale depfile or a shadowing
-- header can never authorize a wrong object. Returns nil when it cannot be
-- computed (a broken source, a missing compiler): then nothing is reused.
local function scan_deps(ctx, target, source, lang)
  local tc = resolve_toolchain(ctx, target)
  local parts = { lang == "cxx" and tc.cxx or tc.cc, "-M" }
  for _, flag in ipairs(compile_flags(ctx, target, lang)) do parts[#parts + 1] = flag end
  parts[#parts + 1] = quote(source)
  local command = "cd " .. quote(ctx.project.rootdir) .. " && " .. table.concat(parts, " ")
  local out = util.exec_capture(command .. " 2>/dev/null")
  if not out or out == "" then return nil end
  local deps = M.parse_depfile(out)
  if #deps == 0 then return nil end
  table.sort(deps)
  return deps
end

-- Try to restore a cached object for one compile. Returns true on a hit.
-- A hit is only possible when an entry could exist, and it is only accepted
-- after recomputing the header closure with the compiler: the stored identity
-- must match the exact current inputs.
local function objcache_restore(ctx, target, source, lang, obj)
  local store = ctx.objcache
  if ctx.generator_pending or ctx.opts.dry_run then return false end
  local deps = depfile_deps(ctx, obj)
  local identity = store:identity(source_material(ctx, target, source, lang, deps))
  local possible = store:has(identity)
  if not possible then
    local approx = store:approx_identity(source_approx_material(ctx, target, source, lang))
    possible = #store:candidates(approx) > 0
    if not possible and store.remote then
      -- A cold checkout has no local index: ask the remote which identities
      -- exist for this approximate key before paying for a compiler scan.
      store:remote_pull_index(approx)
      possible = #store:candidates(approx) > 0
    end
  end
  if not possible then return false end
  local scanned = scan_deps(ctx, target, source, lang)
  if not scanned then return false end
  local exact = store:identity(source_material(ctx, target, source, lang, scanned))
  local obj_path, dep_path = ctx.project:path(obj), ctx.project:path(obj .. ".d")
  local restored = store:restore(exact, obj_path, dep_path)
  if not restored and store.remote then
    if store:remote_fetch(exact, true) then
      restored = store:restore(exact, obj_path, dep_path)
    end
  end
  return restored
end

local function objcache_store(ctx, target, source, lang, obj)
  local store = ctx.objcache
  -- The exact identity includes the full closure (-M: system headers too),
  -- while the stored depfile is the compile's own (-MMD) so a restored build
  -- keeps the fast incremental path.
  local scanned = scan_deps(ctx, target, source, lang)
  if not scanned then return false end
  local identity = store:identity(source_material(ctx, target, source, lang, scanned))
  local stored = store:store(identity, ctx.project:path(obj), ctx.project:path(obj .. ".d"), {
    compiler = resolve_toolchain(ctx, target)[lang == "cxx" and "cxx" or "cc"],
    source = source,
  })
  if stored then
    local approx = store:approx_identity(source_approx_material(ctx, target, source, lang))
    store:link_index(approx, identity)
    if store.remote then
      -- The object is published before its index marker, so a client never
      -- sees an identity whose entry is not there yet.
      store:remote_publish(identity)
      store:remote_push_index(approx, identity)
    end
  end
  return stored
end

-- ---------------------------------------------------------------------------
-- Lua target builders (first generation semantics, kept)
-- ---------------------------------------------------------------------------

local builders = {}

local function check_lua_syntax(project, target)
  for _, file in ipairs(target.files) do
    if file:match("%.lua$") then
      local ok, err = require("luamake.evaluator").check(project:path(file))
      if not ok then
        -- A native LuaNC runtime resolves requires while loading, and this
        -- check has no target module roots; "semantic:" means the file
        -- parsed and only that resolution failed, which the real build does
        -- with the full root set. Only a parse error is a syntax error.
        if not tostring(err):find("semantic:", 1, true) then
          error("syntax error in " .. file .. ": " .. tostring(err), 0)
        end
      end
    end
  end
end

local function module_name(basedir, file)
  local rel = util.relative(basedir, file)
  if rel == ".." or rel:sub(1, 3) == "../" then return nil end
  local name = rel:gsub("%.lua$", ""):gsub("/", ".")
  name = name:gsub("%.init$", "")
  return name
end

function builders.binary(project, target)
  local entry = target:entry()
  if not entry then error("binary target '" .. target.name .. "' has no entry file", 0) end
  local out = target:output_file()
  local root_abs = util.absolute(project.rootdir)
  local dirs = {}
  for _, dir in ipairs(project.includedirs) do dirs[#dirs + 1] = dir end
  for _, dir in ipairs(target.includedirs) do dirs[#dirs + 1] = dir end
  if #dirs == 0 then dirs = { "." } end

  -- Android has no /bin/sh (Termux included): the system shell lives in
  -- /system/bin/sh. The launcher is generated on the machine that runs it,
  -- so the shebang follows the build host.
  local shell = util.exists("/bin/sh") and "/bin/sh" or "/system/bin/sh"
  local lines = {
    "#!" .. shell,
    "_=[[",
    'if [ -n "${LUA:-}" ]; then exec "$LUA" "$0" "$@"; fi',
  }
  -- A launcher generated by a native LuaMake can re-execute it: the binary is
  -- itself a Lua runtime, so the launcher needs no external interpreter while
  -- the binary is still at this path (after a relocation the probes below
  -- apply). This is the same --run-script mode `luamake run` uses.
  local native = util.native_self()
  if native then
    lines[#lines + 1] = "if [ -x " .. util.shell_quote(native) .. " ]; then exec "
      .. util.shell_quote(native) .. ' --run-script "$0" "$@"; fi'
  end
  lines[#lines + 1] = "for candidate in lua lua5.5 lua5.4 lua5.3 lua5.2 lua5.1 luajit; do"
  lines[#lines + 1] = '  if command -v "$candidate" >/dev/null 2>&1; then exec "$candidate" "$0" "$@"; fi'
  lines[#lines + 1] = "done"
  lines[#lines + 1] = 'echo "luamake: no Lua interpreter found (install Lua or set LUA)" >&2'
  lines[#lines + 1] = "exit 127"
  lines[#lines + 1] = "]]"
  lines[#lines + 1] = "-- generated by luamake; do not edit"
  lines[#lines + 1] = "local root = " .. string.format("%q", root_abs)
  lines[#lines + 1] = "package.path = table.concat({"
  for _, dir in ipairs(dirs) do
    local norm = util.normalize(dir)
    if util.is_absolute(norm) then
      lines[#lines + 1] = string.format("  %q,", norm .. "/?.lua")
      lines[#lines + 1] = string.format("  %q,", norm .. "/?/init.lua")
    else
      lines[#lines + 1] = string.format("  root .. %q,", "/" .. norm .. "/?.lua")
      lines[#lines + 1] = string.format("  root .. %q,", "/" .. norm .. "/?/init.lua")
    end
  end
  lines[#lines + 1] = "}, ';') .. ';' .. (package.path or '')"
  lines[#lines + 1] = "dofile(root .. " .. string.format("%q", "/" .. util.normalize(entry)) .. ")"

  if util.write_file_if_changed(project:path(out), table.concat(lines, "\n") .. "\n") then
    util.chmod_x(project:path(out))
  end
  return { out }
end

function builders.bundle(project, target)
  local basedir = target:basedir()
  local modules, seen = {}, {}
  for _, file in ipairs(target.files) do
    local name = module_name(basedir, file)
    if not name or name == "" then
      error("bundle target '" .. target.name .. "': " .. file .. " is outside basedir " .. basedir, 0)
    end
    if seen[name] then
      error("bundle target '" .. target.name .. "': duplicate module " .. name, 0)
    end
    seen[name] = true
    modules[#modules + 1] = { name = name, file = file }
  end
  table.sort(modules, function(a, b) return a.name < b.name end)

  local entry_module = target.entrymodule
  if not entry_module and target.entryfile then entry_module = module_name(basedir, target.entryfile) end
  if not entry_module and #modules > 0 then entry_module = modules[1].name end
  if not entry_module then error("bundle target '" .. target.name .. "' needs an entry module", 0) end

  local out = {
    "-- generated by luamake; do not edit",
    "-- Modules are registered in the standard package.preload table and the",
    "-- entry is loaded with the standard require: the canonical shape for",
    "-- static analysis (and native compilation), no custom loader.",
  }
  for _, module in ipairs(modules) do
    local content = util.read_file(project:path(module.file)) or ""
    if content:sub(-1) ~= "\n" then content = content .. "\n" end
    local quoted = string.format("%q", module.name)
    out[#out + 1] = "if package.preload[" .. quoted .. "] == nil then"
    out[#out + 1] = "package.preload[" .. quoted .. "] = function()"
    out[#out + 1] = content
    out[#out + 1] = "end"
    out[#out + 1] = "end"
  end
  out[#out + 1] = "local __entry = " .. string.format("%q", entry_module)
  out[#out + 1] = "-- Run the entry loader directly instead of require(__entry): while"
  out[#out + 1] = "-- this bundle is being loaded as __entry, Lua 5.1-5.3 and LuaJIT"
  out[#out + 1] = "-- detect a require loop (their sentinel is a userdata on 5.1-5.3 and"
  out[#out + 1] = "-- a light userdata on LuaJIT). The result is stored exactly as"
  out[#out + 1] = "-- require would store it."
  out[#out + 1] = "local __loader = package.preload[__entry]"
  out[#out + 1] = "if __loader then"
  out[#out + 1] = "  local __mod = __loader()"
  out[#out + 1] = "  if __mod == nil then __mod = true end"
  out[#out + 1] = "  package.loaded[__entry] = __mod"
  out[#out + 1] = "  return __mod"
  out[#out + 1] = "end"
  out[#out + 1] = "return require(__entry)"
  local outfile = target:output_file()
  util.write_file_if_changed(project:path(outfile), table.concat(out, "\n") .. "\n")
  return { outfile }
end

local function copy_tree(project, target, outdir)
  local basedir = target:basedir()
  local outputs = {}
  for _, file in ipairs(target.files) do
    local rel = util.relative(basedir, file)
    if rel == ".." or rel:sub(1, 3) == "../" then
      error("target '" .. target.name .. "': " .. file .. " is outside basedir " .. basedir, 0)
    end
    local dest = util.join(outdir, rel)
    local content = util.read_file(project:path(file)) or ""
    if util.read_file(project:path(dest)) ~= content then
      util.write_file(project:path(dest), content)
    end
    outputs[#outputs + 1] = dest
  end
  return outputs
end

builders.static = function(project, target)
  return copy_tree(project, target, target:outputdir())
end

builders.shared = function(project, target)
  return copy_tree(project, target, util.join(target:outputdir(), target.name))
end

builders.test = function() return {} end

builders.headeronly = function() return {} end

-- ---------------------------------------------------------------------------
-- planning
-- ---------------------------------------------------------------------------

local function lua_signature(project, target)
  local parts = {
    "engine=" .. ENGINE_REV,
    "name=" .. target.name,
    "kind=" .. target.kind,
    "basedir=" .. target:basedir(),
    "outputdir=" .. tostring(target:outputdir()),
    "entry=" .. tostring(target:entry()),
    "entrymodule=" .. tostring(target.entrymodule),
  }
  for _, dir in ipairs(target.includedirs) do parts[#parts + 1] = "inc=" .. dir end
  for _, dep in ipairs(target.deps) do parts[#parts + 1] = "dep=" .. dep end
  for _, file in ipairs(target.files) do
    parts[#parts + 1] = file .. ":" .. cache.hash(util.read_file(project:path(file)) or "")
  end
  return cache.hash(table.concat(parts, "\n"))
end

--- Stable signature of a Lua callback: its dumped bytecode when the
-- interpreter supports it, so editing the generator invalidates its outputs.
local function function_signature(fn)
  if not fn then return "" end
  local ok, dumped = pcall(string.dump, fn)
  if ok and type(dumped) == "string" then return cache.hash(dumped) end
  return "unhashable"
end

--- True when every cached output still exists with the recorded content.
local function outputs_unchanged(ctx, entry)
  if not entry.hashes then return true end
  for index, output in ipairs(entry.outputs or {}) do
    if not util.exists(ctx.project:path(output)) then return false end
    if cache.hash(util.read_file(ctx.project:path(output)) or "") ~= entry.hashes[index] then
      return false
    end
  end
  return true
end

--- Plan the target's code generators. Returns task ids and the set of
-- generated files that will be rewritten by a task in this build.
local function plan_generators(ctx, target, dep_ids)
  local project = ctx.project
  local ids, dirty, seen = {}, {}, {}
  for _, generator in ipairs(target.generators or {}) do
    local outputs = generator.outputs or {}
    if #outputs == 0 then
      error("generator '" .. generator.name .. "' of target '" .. target.name
        .. "' declares no outputs", 0)
    end
    for _, output in ipairs(outputs) do
      if seen[output] then error("generator output declared twice: " .. output, 0) end
      seen[output] = true
    end
    local parts = {
      "engine=" .. ENGINE_REV,
      "name=" .. generator.name,
      "command=" .. table.concat(generator.command or {}, " "),
      "run=" .. function_signature(generator.run),
      "signature=" .. tostring(generator.signature),
    }
    for _, input in ipairs(generator.inputs or {}) do
      parts[#parts + 1] = "input=" .. input .. ":" .. cache.hash(util.read_file(project:path(input)) or "")
    end
    for _, output in ipairs(outputs) do parts[#parts + 1] = "output=" .. output end
    local sig = cache.hash(table.concat(parts, "\n"))
    local key = "generator:" .. target.name .. ":" .. generator.name
    local entry = ctx.cache:get(key)
    if entry and entry.sig == sig and outputs_unchanged(ctx, entry) then
      log.debug("generator up to date: " .. target.name .. " " .. generator.name)
    else
      for _, output in ipairs(outputs) do dirty[output] = true end
      -- A generator will rewrite files after planning: no object may be
      -- reused from a scan taken before it runs.
      ctx.generator_pending = true
      ids[#ids + 1] = add_task(ctx, {
        name = "generate " .. target.name .. " " .. generator.name,
        deps = dep_ids,
        run = function(task)
          local absolute_inputs, absolute_outputs = {}, {}
          for _, input in ipairs(generator.inputs or {}) do
            absolute_inputs[#absolute_inputs + 1] = project:path(input)
          end
          for _, output in ipairs(outputs) do
            absolute_outputs[#absolute_outputs + 1] = project:path(output)
          end
          local function fail(message)
            -- Never leave a half-written artifact behind.
            for _, output in ipairs(absolute_outputs) do os.remove(output) end
            error(message, 0)
          end
          for _, output in ipairs(absolute_outputs) do
            util.mkdir_p(util.dirname(output))
          end
          local function execute()
            if generator.run then
              return generator.run({ project = project, target = target,
                inputs = absolute_inputs, outputs = absolute_outputs })
            end
            local function expand(value)
              return (tostring(value):gsub("%$%(([%w_]+)%)", function(name)
                if name == "inputs" then return table.concat(absolute_inputs, " ") end
                if name == "outputs" then return table.concat(absolute_outputs, " ") end
                return "$(" .. name .. ")"
              end))
            end
            local argv = {}
            for _, value in ipairs(generator.command or {}) do argv[#argv + 1] = expand(value) end
            if #argv == 0 then fail("generator '" .. generator.name .. "' has no command or run function") end
            local quoted = {}
            for _, value in ipairs(argv) do quoted[#quoted + 1] = util.shell_quote(value) end
            log.step("generate " .. generator.name .. ": " .. table.concat(argv, " "))
            if not util.exec(table.concat(quoted, " ")) then
              fail("generator '" .. generator.name .. "' command failed: " .. table.concat(argv, " "))
            end
          end
          local ok, err = pcall(execute)
          if not ok then fail("generator '" .. generator.name .. "' failed: " .. tostring(err)) end
          local hashes = {}
          for index, output in ipairs(outputs) do
            if not util.exists(project:path(output)) then
              fail("generator '" .. generator.name .. "' did not produce " .. output)
            end
            hashes[index] = cache.hash(util.read_file(project:path(output)) or "")
          end
          task.outputs = outputs
          ctx.cache:set(key, { sig = sig, outputs = outputs, hashes = hashes })
          -- The outputs changed on disk: memoized content digests are stale.
          ctx.digest_cache = {}
          log.ok("generated " .. generator.name)
        end,
      })
    end
  end
  return ids, dirty
end

local function plan_rules(ctx, target, dep_ids)
  local ids = {}
  for _, rule_name in ipairs(target.rules) do
    local rule = rules.get(rule_name)
    if rule.on_build_file then
      for _, file in ipairs(target.files) do
        local ext = "." .. (util.extension(file) or "")
        local matches = not rule.extensions
        for _, e in ipairs(rule.extensions or {}) do
          if e == ext then matches = true end
        end
        if matches then
          ids[#ids + 1] = add_task(ctx, {
            name = "rule " .. rule_name .. " " .. file,
            deps = dep_ids,
            run = function()
              rule.on_build_file(target, file,
                { project = ctx.project, projectdir = util.absolute(ctx.project.rootdir) })
            end,
          })
        end
      end
    end
  end
  return ids
end

local function plan_lua(ctx, target, dep_ids)
  local project = ctx.project
  check_lua_syntax(project, target)
  local rule_ids = plan_rules(ctx, target, dep_ids)
  local builder = builders[target.kind]
  if not builder then
    ctx.signature[target.name] = cache.hash("phony:" .. target.name)
    return
  end
  local key = "target:" .. target.name
  local sig = lua_signature(project, target)
  ctx.signature[target.name] = sig
  if up_to_date(ctx, key, sig) then
    log.debug("up to date: " .. target.name)
    return
  end
  local id = add_task(ctx, {
    name = "build " .. target.name .. " (" .. target.kind .. ")",
    deps = concat_lists(dep_ids, rule_ids),
    run = function(task)
      local outputs = builder(project, target, ctx.opts) or {}
      task.outputs = outputs
    end,
    sig_key = key,
    sig = sig,
    outputs = {},
    on_success = function(task)
      ctx.cache:set(task.sig_key, { sig = task.sig, outputs = task.outputs })
      log.ok("built " .. target.name .. " (" .. target.kind .. ")")
    end,
  })
  ctx.final[target.name] = id
end

--- Path of the PCM/BMI artifact of one interface unit.
local function pcm_path(target, name)
  local dir = (target:outputdir() or "build") .. "/obj/" .. target.name .. "/pcm"
  return dir .. "/" .. name:gsub("[^%w_.%-]", "-") .. ".pcm"
end

--- Transitive interface closure of one source (partitions included). `own`
-- is the module name when the source is an implementation unit of it.
local function module_closure(imports, declared, source, own)
  local seen = {}
  local function visit(current)
    for _, name in ipairs(imports[current] or {}) do
      local dep = declared[name]
      if dep and not seen[dep] then
        seen[dep] = true
        visit(dep)
      end
    end
    if current == source and own and declared[own] and not seen[declared[own]] then
      seen[declared[own]] = true
      visit(declared[own])
    end
  end
  visit(source)
  return seen
end

--- Clang precompile step: interface -> PCM.
local function precompile_argv(ctx, target, source, pcm, module_files)
  local tc = resolve_toolchain(ctx, target)
  local parts = { tc.cxx, "--precompile", "-x", "c++-module", quote(source), "-o", quote(pcm) }
  parts[#parts + 1] = "-MMD"
  parts[#parts + 1] = "-MF"
  parts[#parts + 1] = quote(pcm .. ".d")
  for _, flag in ipairs(compile_flags(ctx, target, "cxx")) do parts[#parts + 1] = flag end
  for _, item in ipairs(module_files or {}) do
    parts[#parts + 1] = quote("-fmodule-file=" .. item.name .. "=" .. item.path)
  end
  return parts
end

--- Clang step: PCM -> object file.
local function pcm_object_argv(ctx, target, pcm, obj, module_files)
  local tc = resolve_toolchain(ctx, target)
  local parts = { tc.cxx, "-c", quote(pcm), "-o", quote(obj) }
  for _, flag in ipairs(compile_flags(ctx, target, "cxx")) do parts[#parts + 1] = flag end
  for _, item in ipairs(module_files or {}) do
    parts[#parts + 1] = quote("-fmodule-file=" .. item.name .. "=" .. item.path)
  end
  return parts
end

--- Plan C++ module units. GCC compiles every unit with -fmodules-ts (its
-- BMI cache is implicit). Clang precompiles each interface to a PCM, compiles
-- the PCM to an object, and passes -fmodule-file for every transitively
-- imported module (partitions included).
-- Returns { interfaces, imports, declared, ids, module_files, module_deps }.
local function plan_modules(ctx, target, sources, dep_ids, objects, object_sigs)
  local interfaces, imports, declared, implementations, name_of = {}, {}, {}, {}, {}
  for _, source in ipairs(sources) do
    if source_language(source) == "cxx" then
      local text = util.read_file(ctx.project:path(source)) or ""
      local name, is_interface = scan_module_name(text)
      imports[source] = scan_module_imports(text, name)
      if name and is_interface then
        if declared[name] and declared[name] ~= source then
          error("module '" .. name .. "' declared by both " .. declared[name]
            .. " and " .. source, 0)
        end
        declared[name] = source
        name_of[source] = name
        interfaces[source] = true
      elseif name then
        implementations[source] = name
      end
    end
  end
  local info = {
    interfaces = interfaces, imports = imports, declared = declared,
    ids = {}, module_files = {}, module_deps = {},
  }
  if not next(interfaces) then return info end

  local tc = resolve_toolchain(ctx, target)
  local backend = M.modules_backend(tc.cxx)
  if not backend then
    error("C++ modules cannot be built: " .. tostring(M.modules_unavailable_reason(tc.cxx)), 0)
  end
  ctx.modules_enabled = ctx.modules_enabled or {}
  ctx.modules_enabled[target.name] = true
  ctx.modules_backend = ctx.modules_backend or {}
  ctx.modules_backend[target.name] = backend
  ctx.module_hashes = ctx.module_hashes or {}
  local hashes = {}
  for source in pairs(interfaces) do
    hashes[#hashes + 1] = cache.hash(util.read_file(ctx.project:path(source)) or "")
  end
  table.sort(hashes)
  ctx.module_hashes[target.name] = hashes

  -- Interface units must compile after the interfaces they import.
  local order, state = {}, {}
  local function visit(source)
    if state[source] == "done" then return end
    if state[source] == "visiting" then
      error("circular C++ module dependency at " .. source, 0)
    end
    state[source] = "visiting"
    for _, name in ipairs(imports[source] or {}) do
      local dep = declared[name]
      if dep then visit(dep) end
    end
    state[source] = "done"
    order[#order + 1] = source
  end
  for _, source in ipairs(sources) do
    if interfaces[source] then visit(source) end
  end

  local ids = info.ids
  if backend == "gcc" then
    for _, source in ipairs(order) do
      local obj = object_path(target, source)
      -- GCC's BMI cache is implicit: every interface writes
      -- gcm.cache/<module>.gcm (a partition math:ops becomes math-ops.gcm)
      -- in the compiler's working directory, the project root. Treating it as
      -- an output of the interface task makes a missing or corrupted BMI a
      -- rebuild instead of an importer failing with "failed to read compiled
      -- module".
      local gcm = "gcm.cache/" .. name_of[source]:gsub(":", "-") .. ".gcm"
      if not ctx.opts.dry_run then util.mkdir_p(ctx.project:path(util.dirname(obj))) end
      local sig = source_signature(ctx, target, source, "cxx", obj)
      local key = "file:" .. target.name .. ":" .. source
      objects[#objects + 1] = obj
      object_sigs[#object_sigs + 1] = source_content_signature(ctx, target, source, "cxx")
      ctx.compile_commands[#ctx.compile_commands + 1] = {
        directory = util.absolute(ctx.project.rootdir),
        file = util.absolute(ctx.project:path(source)),
        output = obj,
        command = table.concat(object_argv(ctx, target, source, obj, "cxx"), " "),
      }
      local module_deps = {}
      for _, name in ipairs(imports[source] or {}) do
        local dep = declared[name]
        if dep and ids[dep] then module_deps[#module_deps + 1] = ids[dep] end
      end
      info.module_deps[source] = module_deps
      -- Old cache entries may only list the object; the BMI is checked
      -- explicitly so an entry written before this change cannot authorize a
      -- build with no BMI on disk.
      if not up_to_date(ctx, key, sig, { obj, gcm })
        or not util.exists(ctx.project:path(gcm)) then
        ids[source] = add_task(ctx, {
          name = "cxx-module " .. target.name .. " " .. source,
          cmd = object_command(ctx, target, source, obj, "cxx"),
          deps = concat_lists(dep_ids, module_deps),
          sig_key = key,
          sig = sig,
          outputs = { obj, gcm },
          on_success = function(task)
            local final_sig = source_signature(ctx, target, source, "cxx", obj)
            local gcm_data = util.read_file(ctx.project:path(gcm))
            ctx.cache:set(task.sig_key, {
              sig = final_sig,
              outputs = task.outputs,
              digests = gcm_data and { [gcm] = cache.digest128(gcm_data) } or nil,
            })
          end,
        })
      end
    end
    -- Importers and implementation units must wait for every interface they
    -- reach transitively: with the implicit GCC cache there is no command-line
    -- file argument that would make the dependency visible otherwise.
    for _, source in ipairs(sources) do
      if not interfaces[source] and source_language(source) == "cxx" then
        local closure = module_closure(imports, declared, source, implementations[source])
        local deps = {}
        for dep in pairs(closure) do
          if ids[dep] then deps[#deps + 1] = ids[dep] end
        end
        table.sort(deps)
        info.module_deps[source] = deps
      end
    end
    return info
  end

  -- Clang: explicit PCM per interface, in dependency order.
  local pcm_of, pcm_ids = {}, {}
  for _, source in ipairs(order) do
    local name = name_of[source]
    local pcm = pcm_path(target, name)
    pcm_of[source] = pcm
    local closure = module_closure(imports, declared, source)
    local files = {}
    for dep in pairs(closure) do
      files[#files + 1] = { name = name_of[dep], path = pcm_of[dep] }
    end
    table.sort(files, function(a, b) return a.name < b.name end)
    if not ctx.opts.dry_run then util.mkdir_p(ctx.project:path(util.dirname(pcm))) end
    local sig = source_signature(ctx, target, source, "cxx", pcm)
    local key = "pcm:" .. target.name .. ":" .. source
    local argv = precompile_argv(ctx, target, source, pcm, files)
    ctx.compile_commands[#ctx.compile_commands + 1] = {
      directory = util.absolute(ctx.project.rootdir),
      file = util.absolute(ctx.project:path(source)),
      output = pcm,
      command = table.concat(argv, " "),
    }
    if not up_to_date(ctx, key, sig, { pcm }) then
      local module_deps = {}
      for dep in pairs(closure) do
        if pcm_ids[dep] then module_deps[#module_deps + 1] = pcm_ids[dep] end
      end
      pcm_ids[source] = add_task(ctx, {
        name = "cxx-module " .. target.name .. " " .. name,
        cmd = "cd " .. quote(ctx.project.rootdir) .. " && " .. command_line(ctx, argv),
        deps = concat_lists(dep_ids, module_deps),
        sig_key = key,
        sig = sig,
        outputs = { pcm },
        on_success = function(task)
          ctx.cache:set(task.sig_key, {
            sig = task.sig,
            outputs = task.outputs,
            digests = { [pcm] = cache.digest128(util.read_file(ctx.project:path(pcm)) or "") },
          })
        end,
      })
    end
  end

  for _, source in ipairs(order) do
    local obj = object_path(target, source)
    objects[#objects + 1] = obj
    object_sigs[#object_sigs + 1] = source_content_signature(ctx, target, source, "cxx")
    local closure = module_closure(imports, declared, source)
    local files, module_deps = {}, {}
    for dep in pairs(closure) do
      files[#files + 1] = { name = name_of[dep], path = pcm_of[dep] }
      if pcm_ids[dep] then module_deps[#module_deps + 1] = pcm_ids[dep] end
    end
    table.sort(files, function(a, b) return a.name < b.name end)
    if pcm_ids[source] then module_deps[#module_deps + 1] = pcm_ids[source] end
    local sig = source_signature(ctx, target, source, "cxx", obj)
    local key = "file:" .. target.name .. ":" .. source
    local argv = pcm_object_argv(ctx, target, pcm_of[source], obj, files)
    ctx.compile_commands[#ctx.compile_commands + 1] = {
      directory = util.absolute(ctx.project.rootdir),
      file = util.absolute(ctx.project:path(source)),
      output = obj,
      command = table.concat(argv, " "),
    }
    info.module_deps[source] = module_deps
    if not up_to_date(ctx, key, sig, { obj }) then
      ids[source] = add_task(ctx, {
        name = "cxx-module-obj " .. target.name .. " " .. source,
        cmd = "cd " .. quote(ctx.project.rootdir) .. " && " .. command_line(ctx, argv),
        deps = concat_lists(dep_ids, module_deps),
        sig_key = key,
        sig = sig,
        outputs = { obj },
        on_success = function(task)
          local final_sig = source_signature(ctx, target, source, "cxx", obj)
          ctx.cache:set(task.sig_key, { sig = final_sig, outputs = task.outputs })
        end,
      })
    end
  end

  -- PCMs needed by ordinary units: implementations and sources importing
  -- modules. The closure is what Clang really asks for on the command line.
  for _, source in ipairs(sources) do
    if not interfaces[source] and source_language(source) == "cxx" then
      local closure = module_closure(imports, declared, source, implementations[source])
      local files, deps = {}, {}
      for dep in pairs(closure) do
        if pcm_of[dep] then
          files[#files + 1] = { name = name_of[dep], path = pcm_of[dep] }
          if pcm_ids[dep] then deps[#deps + 1] = pcm_ids[dep] end
        end
      end
      table.sort(files, function(a, b) return a.name < b.name end)
      info.module_files[source] = files
      info.module_deps[source] = deps
    end
  end
  return info
end

local function plan_native(ctx, target, dep_ids)
  local project = ctx.project
  local tc = resolve_toolchain(ctx, target)
  local sources = native_sources(target)
  local objects, object_sigs = {}, {}
  local rule_objects = {} -- archives/objects produced by rules, linked last
  local compile_ids = {}
  local has_cxx = false
  local modules = plan_modules(ctx, target, sources, dep_ids, objects, object_sigs)
  local interfaces = modules.interfaces

  -- Custom rules: like xmake, a matching on_build_file rule replaces the
  -- default compile step for that file (the rule is responsible for the object).
  local rule_ids = {}
  for _, source in ipairs(target.files) do
    local matching = {}
    for _, rule_name in ipairs(target.rules) do
      local rule = rules.get(rule_name)
      if rule.on_build_file then
        local ext = "." .. (util.extension(source) or "")
        local matches = not rule.extensions
        for _, e in ipairs(rule.extensions or {}) do
          if e == ext then matches = true end
        end
        if matches then matching[#matching + 1] = { name = rule_name, rule = rule } end
      end
    end
    local source_rule_ids = {}
    for _, item in ipairs(matching) do
      local rule = item.rule
      if rule.on_plan_file then
        -- The rule declares what it will produce so the link command can
        -- include it; the link task already depends on the rule task.
        for _, extra in ipairs(rule.on_plan_file(target, source,
          { project = project, projectdir = util.absolute(project.rootdir) }) or {}) do
          rule_objects[#rule_objects + 1] = extra
        end
      end
      local id = add_task(ctx, {
        name = "rule " .. item.name .. " " .. source,
        deps = dep_ids,
        run = function()
          rule.on_build_file(target, source, { project = project, projectdir = util.absolute(project.rootdir) })
        end,
      })
      source_rule_ids[#source_rule_ids + 1] = id
      rule_ids[#rule_ids + 1] = id
    end

    local lang = source_language(source)
    if lang == "cxx" then has_cxx = true end
    local module_dep_ids = modules.module_deps[source] or {}
    if lang and not interfaces[source] then
      local obj = object_path(target, source)
      if not ctx.opts.dry_run then
        ctx._dirs = ctx._dirs or {}
        local objdir = util.dirname(obj)
        if not ctx._dirs[objdir] then
          ctx._dirs[objdir] = true
          util.mkdir_p(project:path(objdir))
        end
      end
      local sig = source_signature(ctx, target, source, lang, obj)
      local content_sig = source_content_signature(ctx, target, source, lang)
      local key = "file:" .. target.name .. ":" .. source
      objects[#objects + 1] = obj
      object_sigs[#object_sigs + 1] = content_sig
      if lang then
        -- compile_commands.json lists every native source, compiled or not
        ctx.compile_commands[#ctx.compile_commands + 1] = {
          directory = util.absolute(project.rootdir),
          file = util.absolute(project:path(source)),
          output = obj,
          command = table.concat(object_argv(ctx, target, source, obj, lang,
            modules.module_files[source]), " "),
        }
      end
      local generated_now = ctx.generator_dirty and ctx.generator_dirty[source]
      local needs_compile = #matching == 0 and (generated_now or not up_to_date(ctx, key, sig, { obj }))
      local restored = false
      -- The object cache is only consulted when a real compile is needed and
      -- the identity can be computed from stable inputs: not for generated
      -- sources, not for targets with rule tasks (they may rewrite inputs
      -- during the build) and not for C++ modules (the BMI state is not part
      -- of a single object).
      if needs_compile and ctx.objcache and not generated_now and #rule_ids == 0
        and not (ctx.modules_enabled and ctx.modules_enabled[target.name]) then
        restored = objcache_restore(ctx, target, source, lang, obj)
        if restored then
          ctx.cache:set(key, { sig = source_signature(ctx, target, source, lang, obj), outputs = { obj } })
          -- The restored object may differ from the one the current output
          -- was linked from, so the link step must run: a no-op task keeps it
          -- in compile_ids without inventing a fake dependency.
          compile_ids[#compile_ids + 1] = add_task(ctx, {
            name = "objcache " .. target.name .. " " .. source,
            deps = concat_lists(dep_ids, module_dep_ids),
            run = function() end,
          })
        end
      end
      if needs_compile and not restored then
        compile_ids[#compile_ids + 1] = add_task(ctx, {
          name = "cc " .. target.name .. " " .. source,
          cmd = object_command(ctx, target, source, obj, lang, modules.module_files[source]),
          deps = concat_lists(dep_ids, source_rule_ids, module_dep_ids),
          sig_key = key,
          sig = sig,
          outputs = { obj },
          on_success = function(task)
            -- store the signature as it is after the depfile exists, so the
            -- next build is up to date on the first comparison
            local final_sig = source_signature(ctx, target, source, lang, obj)
            ctx.cache:set(task.sig_key, { sig = final_sig, outputs = task.outputs })
            if ctx.objcache then
              -- The identity is recomputed after the compile: it now includes
              -- the fresh depfile closure, so it describes the inputs that
              -- really produced this object.
              objcache_store(ctx, target, source, lang, obj)
            end
          end,
        })
      end
    end
  end

  -- link
  -- Rule-produced archives go after the compiled objects: a static library
  -- only resolves symbols that are already undefined when the linker sees it.
  for _, extra in ipairs(rule_objects) do objects[#objects + 1] = extra end
  local module_ids = {}
  for _, id in pairs(modules.ids) do module_ids[#module_ids + 1] = id end
  local out = native_output(target)
  if not ctx.opts.dry_run then
    util.mkdir_p(project:path(util.dirname(out)))
  end
  local dep_sigs = {}
  local dep_busy = false
  for _, dep in ipairs(dependencies_closure(project, target)) do
    dep_sigs[#dep_sigs + 1] = "dep=" .. dep.name .. ":" .. tostring(ctx.signature[dep.name])
    if ctx.busy[dep.name] then dep_busy = true end
  end

  local sig_parts = {
    "engine=" .. ENGINE_REV,
    "kind=" .. target.kind,
    "tc=" .. tc.cc .. "|" .. tc.cxx .. "|" .. tc.ar,
    "mode=" .. project:mode(),
    "sources=" .. table.concat((function()
      local names = {}
      for _, s in ipairs(sources) do names[#names + 1] = s end
      return names
    end)(), ","),
  }
  for _, s in ipairs(object_sigs) do sig_parts[#sig_parts + 1] = s end
  for _, flag in ipairs(link_flags(project, target)) do sig_parts[#sig_parts + 1] = flag end
  for _, d in ipairs(dep_sigs) do sig_parts[#sig_parts + 1] = d end
  local link_sig = cache.hash(table.concat(sig_parts, "\n"))

  -- Signature seen by dependent targets: includes the objects so a rebuild of
  -- this target invalidates its dependents.
  ctx.signature[target.name] = cache.hash(
    link_sig .. "|" .. table.concat(object_sigs, ",") .. "|" .. tostring(#sources))

  local key = "target:" .. target.name
  local needs_link = #compile_ids > 0 or #rule_ids > 0 or #module_ids > 0 or dep_busy
    or not up_to_date(ctx, key, link_sig, { out })
  ctx.busy[target.name] = needs_link

  local link_id
  local before_link = target.hooks and target.hooks.before_link
  local pre_id
  if before_link then
    pre_id = add_task(ctx, {
      name = "before_link " .. target.name,
      deps = dep_ids,
      run = function() project:run_hook(before_link, target) end,
    })
  end
  if needs_link then
    link_id = add_task(ctx, {
      name = "link " .. target.name,
      cmd = link_command(ctx, target, objects, has_cxx),
      deps = concat_lists(compile_ids, rule_ids, dep_ids, module_ids, pre_id and { pre_id } or {}),
      sig_key = key,
      sig = link_sig,
      outputs = { out },
      on_success = function(task)
        ctx.cache:set(task.sig_key, { sig = task.sig, outputs = task.outputs })
        log.ok("linked " .. target.name .. " -> " .. out)
      end,
    })
  end

  -- rules with on_link hooks
  local final = link_id
  for _, rule_name in ipairs(target.rules) do
    local rule = rules.get(rule_name)
    if rule.on_link then
      final = add_task(ctx, {
        name = "rule " .. rule_name .. " link " .. target.name,
        deps = final and { final } or dep_ids,
        run = function() rule.on_link(target) end,
      })
    end
  end
  local after_link = target.hooks and target.hooks.after_link
  if after_link then
    final = add_task(ctx, {
      name = "after_link " .. target.name,
      deps = final and { final } or dep_ids,
      run = function() project:run_hook(after_link, target) end,
    })
  end
  ctx.final[target.name] = final
end

local function plan_target(ctx, target)
  local dep_ids = {}
  for _, dep in ipairs(target.deps) do
    local id = ctx.final[dep]
    if id then dep_ids[#dep_ids + 1] = id end
  end

  local generator_ids, generator_dirty = plan_generators(ctx, target, dep_ids)
  dep_ids = concat_lists(dep_ids, generator_ids)
  ctx.generator_dirty = generator_dirty

  local before_id
  if target.hooks.before_build then
    before_id = add_task(ctx, {
      name = "before_build " .. target.name,
      deps = dep_ids,
      run = function() ctx.project:run_hook(target.hooks.before_build, target) end,
    })
    dep_ids = { before_id }
  end

  if is_native(target) then
    plan_native(ctx, target, dep_ids)
  else
    plan_lua(ctx, target, dep_ids)
  end

  if target.hooks.build then
    ctx.final[target.name] = add_task(ctx, {
      name = "on_build " .. target.name,
      deps = ctx.final[target.name] and { ctx.final[target.name] } or dep_ids,
      run = function() ctx.project:run_hook(target.hooks.build, target) end,
    })
  end
  if target.hooks.after_build then
    ctx.final[target.name] = add_task(ctx, {
      name = "after_build " .. target.name,
      deps = ctx.final[target.name] and { ctx.final[target.name] } or dep_ids,
      run = function() ctx.project:run_hook(target.hooks.after_build, target) end,
    })
  end
end

-- ---------------------------------------------------------------------------
-- public API
-- ---------------------------------------------------------------------------

--- Minimal JSON encoder for compile_commands.json.
local function json_escape(value)
  return '"' .. tostring(value):gsub('[%z\1-\31\\"]', function(char)
    if char == '"' then return '\\"' end
    if char == "\\" then return "\\\\" end
    if char == "\n" then return "\\n" end
    if char == "\r" then return "\\r" end
    if char == "\t" then return "\\t" end
    return string.format("\\u%04x", char:byte())
  end) .. '"'
end

--- Write compile_commands.json (every native source with its real command).
function M.write_compile_commands(project, entries)
  local seen, unique = {}, {}
  for _, entry in ipairs(entries) do
    local key = entry.file .. "\0" .. entry.command
    if not seen[key] then
      seen[key] = true
      unique[#unique + 1] = entry
    end
  end
  table.sort(unique, function(a, b)
    if a.file ~= b.file then return a.file < b.file end
    return a.command < b.command
  end)
  local lines = { "[" }
  for index, entry in ipairs(unique) do
    lines[#lines + 1] = "  {"
    lines[#lines + 1] = "    \"directory\": " .. json_escape(entry.directory) .. ","
    lines[#lines + 1] = "    \"file\": " .. json_escape(entry.file) .. ","
    lines[#lines + 1] = "    \"output\": " .. json_escape(entry.output) .. ","
    lines[#lines + 1] = "    \"command\": " .. json_escape(entry.command)
    lines[#lines + 1] = "  }" .. (index < #unique and "," or "")
  end
  lines[#lines + 1] = "]"
  util.write_file_atomic_if_changed(project:path("compile_commands.json"), table.concat(lines, "\n") .. "\n")
  return #unique
end

--- Build the given targets and all their dependencies.
function M.build(project, targets, opts)
  opts = opts or {}
  -- on_config hooks and add_configfiles output run before planning: tbox's
  -- interface checks set the configvars its config.h needs.
  project:ensure_configs()
  local order = graph.closure(targets, project.target_map)
  local objcache = opts.objcache_instance
  do
    if objcache then
      -- an explicit instance (tests, embedders) wins over the options
    else
      local enabled = opts.objcache
      if enabled == nil then
        local env = os.getenv("LUAMAKE_OBJCACHE")
        enabled = env == "1" or env == "on" or env == "true"
      end
      if opts.no_objcache then enabled = false end
      if enabled then
        local root = opts.objcache_dir or os.getenv("LUAMAKE_OBJCACHE_DIR") or ".luamake/objcache"
        if not util.is_absolute(root) then root = project:path(root) end
        -- Optional remote cache: explicit configuration only, never
        -- required, and never allowed to fail the build.
        local remote_base = opts.remote_cache or os.getenv("LUAMAKE_REMOTE_CACHE")
        local remote
        if remote_base and remote_base ~= "" and not opts.remote_cache_offline then
          remote = require("luamake.remote").new{
            base = remote_base,
            timeout = opts.remote_cache_timeout
              or tonumber(os.getenv("LUAMAKE_REMOTE_CACHE_TIMEOUT") or ""),
            readonly = opts.remote_cache_readonly
              or os.getenv("LUAMAKE_REMOTE_CACHE_READONLY") == "1",
            max_bytes = opts.remote_cache_max_bytes
              or tonumber(os.getenv("LUAMAKE_REMOTE_CACHE_MAX_BYTES") or ""),
            secret = opts.remote_cache_secret or os.getenv("LUAMAKE_REMOTE_CACHE_SECRET"),
            tmpdir = project:path("build/.remote-cache"),
          }
        end
        objcache = require("luamake.objcache").new{
          root = root,
          verify = opts.objcache_verify or os.getenv("LUAMAKE_OBJCACHE_VERIFY") or "fast",
          budget = opts.objcache_budget or tonumber(os.getenv("LUAMAKE_OBJCACHE_BUDGET")) or 0,
          remote = remote,
        }
      end
    end
  end
  local ctx = {
    project = project,
    opts = opts,
    cache = cache.new(project:path(".luamake/cache.lua")),
    objcache = objcache,
    portable_key = objcache and (opts.objcache_portable
      or os.getenv("LUAMAKE_OBJCACHE_PORTABLE") == "1") or false,
    tasks = {},
    final = {},
    signature = {},
    busy = {},
    toolchains = {},
    compile_commands = {},
  }

  for _, target in ipairs(order) do
    if target.hooks.config and not target._config_ran then
      target._config_ran = true
      if type(target.hooks.config) == "string" then
        project:run_module(target.hooks.config, target)
      else
        target.hooks.config(target)
      end
    end
    plan_target(ctx, target)
  end

  local scheduler = Scheduler.new{
    jobs = opts.jobs or 1,
    dry_run = opts.dry_run or false,
    verbose = opts.verbose or false,
    keep_going = opts.keep_going or false,
  }
  local ok = scheduler:run(ctx.tasks)

  ctx.cache:save()
  save_probe_cache(ctx)
  if objcache then
    objcache:enforce_budget()
    if opts.objcache_stats or opts.verbose then
      log.info(objcache:report())
      if objcache.remote then log.info(objcache.remote:report()) end
    end
  end
  if not opts.dry_run and not opts.no_compile_commands then
    M.write_compile_commands(project, ctx.compile_commands)
  end

  if not ok then
    for _, err in ipairs(scheduler.errors) do
      log.error(err.task.name .. " failed")
      if err.task.cmd then print("  command: " .. err.task.cmd) end
      local out = (err.output or ""):gsub("%s+$", "")
      if out ~= "" then print("  " .. out:gsub("\n", "\n  ")) end
    end
    error("build failed", 0)
  end
end

M.builders = builders
M.ENGINE_REV = ENGINE_REV

return M
