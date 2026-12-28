-- In-process chunk compiler / binary-chunk compiler for Native Dynamic hosts.
--
-- Loaded as a Native Dynamic module into the host state: the main chunk
-- returns a dispatcher used by the runtime loader:
--   op == "load": compile a load() source chunk (wrapped as a function body)
--   op == "dump": recompile a function selected from a string.dump snapshot
-- Both return a native program blob or nil plus the reference-formatted
-- error message.  No subprocess, no C compiler and no file round trip are
-- involved.
local parser = require("luanc.frontend.parser")
local diagnostics = require("luanc.frontend.diagnostics")
local static_load = require("luanc.semantic.static_load")
local resolver = require("luanc.semantic.resolve")
local lower = require("luanc.ir.lower")
local verify = require("luanc.ir.verify")
local types = require("luanc.analysis.types")
local fold = require("luanc.optimize.fold")
local dce = require("luanc.optimize.dce")
local cse = require("luanc.optimize.cse")
local x64emit = require("luanc.backend.arm64.emit")
local undump = require("luanc.backend.x64.undump")
local serialize_lncir = require("luanc.ir.serialize_lncir")
local prof = require("luanc.profile")

local LOAD_PRE = "local _ENV = ... return function(...) "
local LOAD_POST = "\nend\n"

local function run_pipeline(source, chunkname, optimize, wrap, target_id, strip, source_kind, entry_mode, ir_mode)
  local text = wrap and (LOAD_PRE .. source .. LOAD_POST) or source
  local timed = prof.enabled()
  local function tm(name, fn)
    if not timed then return fn() end
    local t = os.clock()
    local r = fn()
    prof.record(name, os.clock() - t)
    return r
  end
  -- load() source is never a file: a leading '#' is a syntax error (only
  -- loadfile skips a shebang, and the runtime blanks it before compiling).
  local parse_opts = (not wrap) and { no_shebang = true } or nil
  local function pipeline()
    local chunk = tm("fast:parse", function() return parser.parse(text, chunkname, parse_opts) end)
    -- Static load resolution only reacts to the identifier `load`; avoid
    -- two whole-AST traversals when the source cannot contain a load call.
    if source:find("load", 1, true) then
      tm("fast:static", function()
        static_load.rewrite(chunk, { unsafe = static_load.load_reassigned(chunk) })
      end)
    end
    local resolved = tm("fast:resolve", function() return resolver.resolve(chunk, chunkname) end)
    local lowered = tm("fast:lower", function() return lower.lower(resolved, { source = chunkname }) end)
    -- Raw load source (source_kind 2): expose the main chunk's _ENV as its
    -- first upvalue, like a PUC-loaded chunk, instead of a factory wrapper.
    -- The runtime's entry_mode 1 creates the closure and initializes that
    -- upvalue to the load() environment; the emitter writes it into the
    -- main chunk's _ENV slot.
    local raw_env = (source_kind == 2)
    if raw_env then
      local root = lowered.functions[1]
      root.upvalues = { { name = "_ENV", from_upvalue = 1 } }
    end
    tm("fast:verify", function() verify.verify_all(lowered) end)
    if optimize > 0 then
      tm("fast:fold", function() fold.run(lowered) end)
    end
    -- Lightweight tier: for small chunks the type analysis and DCE cost
    -- more than they save in code size/run time (a dynamic chunk is often
    -- compiled once and called once).  Skipping them is semantics-
    -- preserving (they only remove dead instructions); -O2 keeps the full
    -- optimizing pipeline and LUANC_FAST_TIER_MAX=0 disables this tier.
    local tier_max = tonumber(os.getenv("LUANC_FAST_TIER_MAX") or "96") or 96
    local small = false
    if optimize == 1 and tier_max > 0 then
      local ninstr = 0
      for _, fn in ipairs(lowered.functions) do
        for _, block in ipairs(fn.blocks) do
          ninstr = ninstr + #block.instrs
          if ninstr > tier_max then break end
        end
        if ninstr > tier_max then break end
      end
      small = ninstr <= tier_max
      if small then
        lowered.fast_tier = true
      end
    end
    if not small then
      tm("fast:types", function() types.analyze(lowered) end)
    end
    if optimize >= 2 then
      tm("fast:cse", function() cse.run(lowered) end)
    end
    if optimize > 0 and not small then
      tm("fast:dce", function() dce.run(lowered) end)
    end
    local opts = {
      optimize = optimize,
      source_text = source,
      source_kind = source_kind or 0,
      entry_mode = entry_mode or 0,
      env_upvalue = raw_env,
    }
    if target_id then
      local target = lowered.functions[target_id + 1]
      if not target then error("dump: unknown function id " .. tostring(target_id)) end
      if strip then
        for _, fn in ipairs(lowered.functions) do
          fn.source = "=?"
          fn.slotnames = {}
          fn.local_ranges = {}
          for _, uv in ipairs(fn.upvalues or {}) do uv.name = "(no name)" end
          for _, block in ipairs(fn.blocks) do
            for _, instr in ipairs(block.instrs) do instr.line = -1 end
          end
        end
      end
      opts.entry_id = target_id
      opts.entry_mode = 1
      opts.entry_nup = #(target.upvalues or {})
    elseif raw_env then
      local root = lowered.functions[1]
      opts.entry_id = 0
      opts.entry_mode = 1
      opts.entry_nup = #(root.upvalues or {})
    end
    lowered.mode = "dynamic"
    if ir_mode then return tm("fast:lncir", function() return serialize_lncir.serialize(lowered) end) end
    return tm("fast:x64", function() return x64emit.emit(lowered, opts) end)
  end
  local ok, result = pcall(pipeline)
  if ok then return result end
  local ok2, err2 = pcall(parser.parse, source, chunkname, parse_opts)
  if not ok2 and diagnostics.is(err2) then
    return nil, diagnostics.render(err2)
  end
  return nil, diagnostics.render(result)
end

local function compile_dispatch(op, a, b, c, d, e, f)
  diagnostics.set_style("reference")
  if op == "load-ir" then
    local source, chunkname, optimize = a, b, c
    optimize = tonumber(optimize) or 1
    return run_pipeline(source, chunkname, optimize, false, nil, false, 2, 1, true)
  end
  if op == "undump" then
    local data = a
    local lowered, err = undump.translate(data)
    if not lowered then return nil, err end
    local ok, blob = pcall(function()
      verify.verify_all(lowered)
      local root = lowered.functions[1]
      return x64emit.emit(lowered, {
        optimize = 0,
        entry_mode = 1,
        entry_id = 0,
        entry_nup = #(root.upvalues or {}),
      })
    end)
    if not ok then return nil, diagnostics.render(blob) end
    return blob
  end
  if op == "dump" then
    local source, chunkname, kind, target_id, strip, optimize = a, b, c, d, e, f
    optimize = tonumber(optimize) or 1
    return run_pipeline(source, chunkname, optimize, kind == 1, target_id,
      strip ~= 0, kind or 0, 1)
  end
  -- "load": (source, chunkname, optimize).  Raw source becomes the entry
  -- function itself (source_kind 2); kind 1 is the historical wrapped form
  -- kept for string.dump snapshots produced before the raw-source change.
  local source, chunkname, optimize = a, b, c
  optimize = tonumber(optimize) or 1
  return run_pipeline(source, chunkname, optimize, false, nil, false, 2, 1)
end

return compile_dispatch
