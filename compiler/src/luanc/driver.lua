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

local M = {}

M.VERSION = "0.1.0-nc1"

-- Modes:
--   "bundle"  - interpreter + program (compatibility reference, not AOT)
--   "compat"  - AOT with a dynamic runtime and documented interpreter hooks
--   "strict"  - AOT with no Lua interpreter/bytecode VM in the executable
M.MODES = { bundle = true, compat = true, strict = true }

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

  local resolved = resolver.resolve(chunk, chunkname)
  if opts.emit == "resolved" then return { stage = "resolved", resolved = resolved } end

  local lowered = lower.lower(resolved, { source = chunkname })
  local warnings = verify.verify_all(lowered)
  local optimize = opts.optimize or 1
  if optimize > 0 then
    fold.run(lowered)
  end
  types.analyze(lowered)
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

  local function add(name, source, chunkname)
    if seen[name] then return end
    local m = { name = name, source = source, chunkname = chunkname }
    seen[name] = m
    modules[#modules + 1] = m
    queue[#queue + 1] = m
  end

  add(ENTRY, entry_source, entry_name or "=(source)")
  local qi = 1
  while qi <= #queue do
    local m = queue[qi]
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
              if not source then
                diagnostics.raise("semantic", m.chunkname, first.line, first.col,
                  "module '" .. first.value .. "' not found")
              end
              add(first.value, source, chunkname or ("@" .. first.value))
            end
          elseif first and mode == "strict" then
            diagnostics.raise("semantic", m.chunkname, first.line, first.col,
              "dynamic require(...) cannot be resolved in strict AOT mode; use a manifest")
          end
        end
      end
    end)
  end

  local offset = 0
  for _, m in ipairs(modules) do
    m.offset = offset
    offset = offset + #m.resolved.functions
  end

  local all = {}
  local modinfo = {}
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
    if m.name ~= ENTRY then
      modinfo[#modinfo + 1] = { name = m.name, fnid = m.offset }
    end
  end

  local merged = {
    source = entry_name,
    functions = all,
    modules = modinfo,
    entry_id = 0,
    mode = mode,
  }
  local warnings = verify.verify_all(merged)
  local optimize = opts.optimize or 1
  if optimize > 0 then fold.run(merged) end
  types.analyze(merged)
  if optimize > 0 then dce.run(merged) end
  merged.warnings = warnings
  if opts.backend then return opts.backend(merged, opts) end
  return { stage = "ir", ir = merged, warnings = warnings }
end

function M.dump_ir(lowered)
  return dump.dump(lowered)
end

return M
