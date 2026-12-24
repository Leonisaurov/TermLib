-- Compiler driver: source -> parser -> resolver -> IR -> verify -> backend.
--
-- Every stage is a separate module; the driver only sequences them and
-- applies the requested options.  This is the entry point used by the CLI,
-- by tests and (later) by luamake and TermLib Studio.

local parser = require("luanc.frontend.parser")
local resolver = require("luanc.semantic.resolve")
local lower = require("luanc.ir.lower")
local verify = require("luanc.ir.verify")
local dump = require("luanc.ir.dump")
local types = require("luanc.analysis.types")
local fold = require("luanc.optimize.fold")
local dce = require("luanc.optimize.dce")
local diagnostics = require("luanc.frontend.diagnostics")
local ast = require("luanc.frontend.ast")
local profile = require("luanc.profile")

local M = {}

M.VERSION = "0.1.0-alpha.1"

-- Modes:
--   "bundle"  - interpreter + program (compatibility reference, not AOT)
--   "compat"  - AOT with a dynamic runtime and documented interpreter hooks
--   "strict"  - AOT with no Lua interpreter/bytecode VM in the executable
--   "dynamic" - strict plus a Native Dynamic loader: chunks that cannot be
--               resolved statically are compiled to native modules at run
--               time (needs LuaNC and a C toolchain installed)
M.MODES = { bundle = true, compat = true, strict = true, dynamic = true }

function M.parse(source, chunkname)
  return parser.parse(source, chunkname)
end

function M.resolve(chunk, chunkname)
  return resolver.resolve(chunk, chunkname)
end

function M.lower(resolved, opts)
  return lower.lower(resolved, opts)
end

-- Compile source text.  Returns a result table:
--   { stage = "ast" | "ir" | ... , ... }
function M.compile_string(source, chunkname, opts)
  opts = opts or {}
  chunkname = chunkname or "=(source)"
  local mode = opts.mode or "strict"
  if not M.MODES[mode] then error("unknown compilation mode '" .. tostring(mode) .. "'") end

  local chunk = parser.parse(source, chunkname)
  if opts.emit == "ast" then return { stage = "ast", ast = chunk } end

  if opts.static_load ~= false then
    local static_load = require("luanc.semantic.static_load")
    static_load.rewrite(chunk, { unsafe = static_load.load_reassigned(chunk) })
  end

  local resolved = resolver.resolve(chunk, chunkname)
  if opts.emit == "resolved" then return { stage = "resolved", resolved = resolved } end

  local lowered = lower.lower(resolved, { source = chunkname })
  local warnings = verify.verify_all(lowered)
  local optimize = opts.optimize or 1
  if optimize > 0 then
    fold.run(lowered)
  end
  types.analyze(lowered)
  if optimize >= 2 then
    local cse = require("luanc.optimize.cse")
    cse.run(lowered)
  end
  if optimize > 0 then
    dce.run(lowered)
  end
  lowered.warnings = warnings
  lowered.mode = mode

  if opts.emit == "ir" then return { stage = "ir", ir = lowered, warnings = warnings } end

  -- Code generation is wired in by the C backend (NC2).
  if opts.backend then
    return opts.backend(lowered, opts)
  end
  return { stage = "ir", ir = lowered, warnings = warnings }
end

function M.compile_file(path, opts)
  local f, err = io.open(path, "rb")
  if not f then return nil, err end
  local source = f:read("*a")
  f:close()
  return M.compile_string(source, "@" .. path, opts)
end

-- Compile a whole project: the entry chunk plus every module reachable
-- through static require("literal") calls.
--
-- opts.read_module(name) -> source, chunkname (or nil when not found).
-- Every module is compiled as an independent root chunk; function ids are
-- remapped into one global space and the runtime registry maps module
-- names to their loader closures.
function M.compile_project(entry_source, entry_name, opts)
  opts = opts or {}
  local read_module = opts.read_module
  local mode = opts.mode or "strict"
  if not M.MODES[mode] then error("unknown compilation mode '" .. tostring(mode) .. "'") end
  local ENTRY = "@entry"
  local modules, seen, queue = {}, {}, {}
  -- Modules the runtime preloads (package.loaded): require("math") is
  -- valid Lua even though there is no math.lua to compile.
  local preloaded = {
    _G = true, coroutine = true, table = true, io = true, os = true,
    string = true, math = true, utf8 = true, package = true, debug = true,
  }

  local bychunk = {}
  local function add(name, source, chunkname)
    if seen[name] then return end
    -- One file, two names ("a.b" and "a/b"): both names must resolve to the
    -- same module, so it is compiled once and the second name aliases it.
    -- The same chunk name with different content is ambiguous, not an alias.
    local prev = chunkname and bychunk[chunkname]
    if prev then
      if prev.source ~= source then
        error(string.format(
          "modules %q and %q share the chunk name %q but have different source",
          prev.name, name, chunkname))
      end
      seen[name] = prev
      prev.aliases = prev.aliases or {}
      prev.aliases[#prev.aliases + 1] = name
      return
    end
    local m = { name = name, source = source, chunkname = chunkname }
    seen[name] = m
    if chunkname then bychunk[chunkname] = m end
    modules[#modules + 1] = m
    queue[#queue + 1] = m
  end

  add(ENTRY, entry_source, entry_name or "=(source)")
  -- Extra modules (manifest): compiled and registered even when no static
  -- require reaches them, so run-time require can select them.
  for _, m in ipairs(opts.extra_modules or {}) do
    if not seen[m.name] then
      local source, chunkname = m.source, m.chunkname
      if not source and m.from_root and read_module then
        source, chunkname = read_module(m.name)
      end
      if not source then
        diagnostics.raise("semantic", entry_name or "=(source)", 1, 1,
          "module '" .. m.name .. "' listed in the manifest was not found")
      end
      add(m.name, source, chunkname or ("@" .. m.name))
    end
  end
  local qi = 1
  local t_front = profile.now()
  while qi <= #queue do    local m = queue[qi]
    qi = qi + 1
    m.chunk = parser.parse(m.source, m.chunkname)
    m.resolved = resolver.resolve(m.chunk, m.chunkname)
    ast.walk(m.chunk, function(node)
      if node.kind == "Call" and node.callee.kind == "Name" then
        local b = node.callee.binding
        if b and b.kind == "global" and b.name == "require" then
          local first = node.args[1]
          if first and first.kind == "String" then
            if not seen[first.value] then
              local source, chunkname
              if read_module then source, chunkname = read_module(first.value) end
              if source then
                add(first.value, source, chunkname or ("@" .. first.value))
              elseif mode ~= "dynamic" and not preloaded[first.value]
                     and not (opts.runtime_modules and opts.runtime_modules[first.value]) then
                -- A native module preloaded by the executable resolves at
                -- run time through package.preload; the graph does not
                -- need a Lua source for it.  In dynamic mode an unresolved
                -- module stays a runtime require: the native runtime
                -- searches package.path.
                diagnostics.raise("semantic", m.chunkname, first.line, first.col,
                  "module '" .. first.value .. "' not found")
              end
            end
          elseif first and mode == "strict" and not opts.manifest then
            diagnostics.raise("semantic", m.chunkname, first.line, first.col,
              "dynamic require(...) cannot be resolved in strict AOT mode; use a manifest")
          end
        end
      end
    end)
  end

  -- Static resolution of load("literal") needs the whole program to know
  -- whether the global load is ever rebound (it is conservative: any
  -- rebinding disables the rewrite).  The parsed ASTs are rewritten in
  -- place and only the modules that changed are resolved again.
  if opts.static_load ~= false then
    local static_load = require("luanc.semantic.static_load")
    local unsafe = false
    for _, m in ipairs(modules) do
      if static_load.load_reassigned(m.chunk) then unsafe = true; break end
    end
    for _, m in ipairs(modules) do
      if static_load.rewrite(m.chunk, { unsafe = unsafe }) > 0 then
        m.resolved = resolver.resolve(m.chunk, m.chunkname)
      end
    end
  end

  profile.record("frontend", profile.now() - t_front)

  local offset = 0
  for _, m in ipairs(modules) do
    m.offset = offset
    offset = offset + #m.resolved.functions
  end

  -- Reproducible artifact cache: the key covers everything that can
  -- change the executable, and the module graph is fully known here.
  local cache, cachekey
  if opts.cache then
    cache = require("luanc.cache")
    local optimize = opts.optimize or 1
    local parts = { "luanc", M.VERSION, mode, optimize,
      opts.cc or os.getenv("CC") or "cc",
      opts.cflags or os.getenv("LUANC_CFLAGS") or "", opts.emit or "exe" }
    local ok, emitmod = pcall(require, "luanc.backend.c.emit")
    if ok then
      for _, rf in ipairs({ "luanc_rt.h", "luanc_rt.c", "luanc_lib.c",
                            "luanc_pattern.c", "luanc_pattern.h" }) do
        local f = io.open(emitmod.runtime_dir .. "/" .. rf, "rb")
        if f then
          local s = f:read("*a")
          f:close()
          parts[#parts + 1] = rf
          parts[#parts + 1] = s
        end
      end
    end
    for _, m in ipairs(modules) do
      parts[#parts + 1] = m.name
      parts[#parts + 1] = m.source
    end
    -- Native module configuration is part of the artifact identity: the
    -- same Lua sources with a different C module set must not share an
    -- executable cache entry.
    if opts.interop then
      parts[#parts + 1] = "interop"
      for _, m in ipairs(opts.interop.modules or {}) do
        parts[#parts + 1] = tostring(m.name) .. ":" .. tostring(m.open)
        for _, inc in ipairs(m.include or {}) do parts[#parts + 1] = inc end
        for _, def in ipairs(m.defines or {}) do parts[#parts + 1] = def end
        for _, l in ipairs(m.ldflags or {}) do parts[#parts + 1] = l end
        for _, src in ipairs(m.sources or {}) do
          parts[#parts + 1] = src
          local f = io.open(src, "rb")
          if f then parts[#parts + 1] = f:read("*a"); f:close() end
        end
      end
      for _, inc in ipairs(opts.interop.include or {}) do parts[#parts + 1] = inc end
      for _, l in ipairs(opts.interop.ldflags or {}) do parts[#parts + 1] = l end
      -- The SDK implementation itself is part of the artifact.
      if emitmod then
        local idir = os.getenv("LUANC_INTEROP_DIR")
        if not idir or idir == "" then
          local repo = emitmod.runtime_dir:match("^(.*)/src/luanc/backend/c/runtime$")
          idir = repo and (repo .. "/interop") or emitmod.runtime_dir:gsub("/runtime$", "")
        end
        for _, rel in ipairs({ "src/lnc_api.c", "src/lnc_aux.c",
                               "include/luanc/lnc.h", "include/luanc/lnc_aux.h",
                               "include/luanc/lnc_host.h" }) do
          local f = io.open(idir .. "/" .. rel, "rb")
          if f then parts[#parts + 1] = rel; parts[#parts + 1] = f:read("*a"); f:close() end
        end
      end
    end
    cachekey = cache.key(parts)
    if opts.output and (opts.emit or "exe") == "exe" then
      local hit = cache.fetch(cachekey, "exe")
      if hit and cache.restore(hit, opts.output) then
        return { stage = "exe", path = opts.output, cached = true }
      end
    end
  end

  local all = {}
  local modinfo = {}
  local units = {}
  local t_lower = profile.now()
  for _, m in ipairs(modules) do
    local lowered = lower.lower(m.resolved, { source = m.chunkname })
    for _, fn in ipairs(lowered.functions) do
      fn.id = fn.id + m.offset
      if fn.parent ~= nil then fn.parent = fn.parent + m.offset end
      for _, block in ipairs(fn.blocks) do
        for _, instr in ipairs(block.instrs) do
          if instr.op == "CLOSURE" then instr.fid = instr.fid + m.offset end
        end
      end
      all[fn.id + 1] = fn
    end
    units[#units + 1] = {
      name = (m.name ~= ENTRY) and m.name or nil,
      fnid = m.offset,
      count = #m.resolved.functions,
    }
    if m.name ~= ENTRY then
      -- Another require name for the same source chunk (e.g. a module and
      -- its init.lua path) is carried as an alias of the same function.
      modinfo[#modinfo + 1] = { name = m.name, fnid = m.offset, aliases = m.aliases }
    end
  end

  local merged = {
    source = entry_name,
    functions = all,
    modules = modinfo,
    units = units,
    entry_id = 0,
    mode = mode,
  }
  profile.record("lower", profile.now() - t_lower)
  local t_opt = profile.now()
  local warnings = verify.verify_all(merged)
  local optimize = opts.optimize or 1
  if optimize > 0 then fold.run(merged) end
  types.analyze(merged)
  if optimize >= 2 then
    local cse = require("luanc.optimize.cse")
    cse.run(merged)
  end
  if optimize > 0 then dce.run(merged) end
  merged.warnings = warnings
  profile.record("optimize", profile.now() - t_opt)
  if opts.backend then
    local result = profile.span("backend", opts.backend, merged, opts)
    if cache and cachekey and result.stage == "exe" and result.path then
      cache.store(cachekey, result.path)
    end
    return result
  end
  return { stage = "ir", ir = merged, warnings = warnings }
end

-- Build a project described by a manifest file (see luanc.manifest).
-- opts may override optimize/mode/output/emit; opts.cache (default true
-- for executables) enables the reproducible artifact cache.
function M.compile_manifest(path, opts)
  opts = opts or {}
  local manifest = require("luanc.manifest")
  local tbl, err = manifest.load(path, opts.loader)
  if not tbl then error(err, 0) end
  if opts.optimize then tbl.optimize = opts.optimize end
  if opts.mode then tbl.mode = opts.mode end
  if opts.output then tbl.output = opts.output end
  local root = tbl.root
  -- Extra module roots: real applications (TermLib's apps) mix their own
  -- modules with the library's, and one root cannot name both.
  local roots = { root }
  for _, extra in ipairs(tbl.roots or {}) do
    local s = tostring(extra)
    local absolute = s:match("^[/\\]") or s:match("^%a:[/\\]")
    roots[#roots + 1] = absolute and s or (tbl.dir .. "/" .. s)
  end
  local function read_file(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
  end
  local function read_module(name)
    local rel = name:gsub("%.", "/")
    for _, r in ipairs(roots) do
      for _, cand in ipairs({ r .. "/" .. rel .. ".lua", r .. "/" .. rel .. "/init.lua" }) do
        local src = read_file(cand)
        if src then return src, "@" .. cand end
      end
    end
    return nil
  end
  local main_source = read_file(tbl.dir .. "/" .. tbl.main)
  if not main_source then
    error("cannot read main '" .. tbl.dir .. "/" .. tbl.main .. "'", 0)
  end
  local extras = manifest.asset_modules(tbl, read_file)
  -- Native modules (compiler/interop): resolve every path against the
  -- manifest directory so the build does not depend on the caller's cwd.
  local interop = tbl.interop
  if interop then
    local function resolve(p)
      local s = tostring(p)
      if s:match("^[/\\]") or s:match("^%a:[/\\]") then return s end
      return tbl.dir .. "/" .. s
    end
    local r = { modules = {}, include = {}, ldflags = interop.ldflags }
    for _, m in ipairs(interop.modules or {}) do
      local mr = { name = m.name, open = m.open, defines = m.defines,
                   ldflags = m.ldflags, sources = {}, include = {} }
      for _, s in ipairs(m.sources or {}) do mr.sources[#mr.sources + 1] = resolve(s) end
      for _, s in ipairs(m.include or {}) do mr.include[#mr.include + 1] = resolve(s) end
      r.modules[#r.modules + 1] = mr
    end
    for _, s in ipairs(interop.include or {}) do r.include[#r.include + 1] = resolve(s) end
    interop = r
  end
  local runtime_modules
  if interop then
    runtime_modules = {}
    for _, m in ipairs(interop.modules or {}) do runtime_modules[m.name] = true end
  end
  local o = {
    emit = opts.emit or "exe",
    output = tbl.output,
    optimize = tbl.optimize or opts.optimize or 1,
    mode = tbl.mode or opts.mode,
    explain = opts.explain,
    cache = opts.cache ~= false,
    manifest = true,
    read_module = read_module,
    extra_modules = extras,
    runtime_modules = runtime_modules,
    interop = interop,
    cc = opts.cc,
    cflags = opts.cflags,
  }
  if o.emit == "exe" and not o.cache then o.cache = false end
  if o.emit ~= "exe" then o.cache = false end
  if opts.backend then
    o.backend = opts.backend
  elseif o.emit == "exe" or o.emit == "c" then
    local backend = require("luanc.backend.c")
    o.backend = function(lowered, lopts) return backend.compile(lowered, lopts) end
  end
  return M.compile_project(main_source, "@" .. tbl.dir .. "/" .. tbl.main, o)
end

function M.dump_ir(lowered)
  return dump.dump(lowered)
end

return M
