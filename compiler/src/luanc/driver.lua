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
  if (opts.optimize or 1) > 0 then
    fold.run(lowered)
  end
  types.analyze(lowered)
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

function M.dump_ir(lowered)
  return dump.dump(lowered)
end

return M
