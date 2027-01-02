-- Dead code elimination over the CFG (NC5).
--
-- A backwards liveness analysis (live-in = use U (live-out - def), joined
-- over successors) decides which definitions are never read.  An
-- instruction is removed only when every definition it makes is dead AND
-- it cannot have an observable side effect:
--
--   * moves, loads, table/closure/cell creation, upvalue and cell reads,
--     and `not` are pure;
--   * arithmetic and comparisons are removed only when the type analysis
--     proved integer operands, so they cannot raise or call a metamethod;
--   * calls, stores, indexing, varargs (they set `top`), control flow,
--     <close> handling and returns are always kept.
--
-- Liveness uses whole-block sets; a dynamic result window (nres/n = -1)
-- is treated as defining every slot above its base, which is conservative.
-- The analysis is monotone, so sets only grow: no per-round copies.

local ir = require("luanc.ir.ir")
local types = require("luanc.analysis.types")
local profile = require("luanc.profile")

local M = {}

local PURE = {
  MOVE = true, LOADK = true, LOADNIL = true, NEWTABLE = true, GETUPVAL = true,
  GETCELL = true, NEWCELL = true, CLOSURE = true, NOT = true,
}

-- A named local stays observable through debug.getlocal until its scope
-- ends (and its declaration store happens just before its recorded range
-- starts): a definition into an active local slot is never dead code even
-- when every Lua-level read was constant-folded.
local function active_local(instr, ranges)
  if instr.dst == nil or instr.seq == nil or not ranges then return false end
  local list = ranges[instr.dst]
  if not list then return false end
  local seq = instr.seq
  for _, rg in ipairs(list) do
    if seq == rg.start_seq - 1
      or (rg.start_seq <= seq and seq < (rg.end_seq or math.huge)) then
      return true
    end
  end
  return false
end

function M.removable(instr, fn, ranges)
  -- Clearing a slot releases a reference the GC can observe (weak
  -- tables, memory): never remove nil stores even when the slot is dead.
  if instr.op == "LOADNIL" or instr.op == "SCRUB" or instr.op == "SCRUBCELL" then
    return false
  end
  if active_local(instr, ranges) then return false end
  if instr.op == "LOADK" then
    local c = fn and fn.consts[instr.k]
    return not (c and c.kind == "nil")
  end
  if PURE[instr.op] then return true end
  -- Proven integer operations cannot fail, allocate or run metamethods.
  return types.classify(instr) ~= nil
end

-- Range helpers: uses cover count+1 slots (function/base plus results),
-- defs cover count slots, and a dynamic count (-1/nil) means "to the end".
local function use_range(set, from, count, nslots)
  if count == nil or count < 0 then
    for s = from, nslots - 1 do set[s] = true end
  else
    for s = from, from + count do set[s] = true end
  end
end

local function def_range(set, from, count, nslots)
  if count == nil or count < 0 then
    for s = from, nslots - 1 do set[s] = true end
  else
    for s = from, from + count - 1 do set[s] = true end
  end
end

-- Fills `uses` and `defs` of one instruction.  No closures are created:
-- this runs for every instruction of every round.
local function effects(fn, instr, byid, uses, defs)
  local op = instr.op
  local nslots = fn.nslots
  if op == "MOVE" then uses[instr.src] = true; defs[instr.dst] = true
  elseif op == "LOADK" or op == "LOADNIL" or op == "NEWTABLE" then defs[instr.dst] = true
  elseif op == "GETTABLE" then uses[instr.obj] = true; uses[instr.key] = true; defs[instr.dst] = true
  elseif op == "SETTABLE" then uses[instr.table] = true; uses[instr.key] = true; uses[instr.value] = true
  elseif op == "GETFIELD" then uses[instr.obj] = true; defs[instr.dst] = true
  elseif op == "SETFIELD" then uses[instr.obj] = true; uses[instr.src] = true
  elseif op == "SETLIST" then
    uses[instr.table] = true
    use_range(uses, instr.base, instr.count, nslots)
  elseif op == "GETUPVAL" then defs[instr.dst] = true
  elseif op == "SETUPVAL" then uses[instr.src] = true
  elseif op == "NEWCELL" then
    defs[instr.dst] = true
    if instr.src then uses[instr.src] = true end
  elseif op == "GETCELL" then uses[instr.cell] = true; defs[instr.dst] = true
  elseif op == "SETCELL" then uses[instr.cell] = true; uses[instr.src] = true
  elseif op == "CLOSURE" then
    defs[instr.dst] = true
    local target = byid[instr.fid]
    if target then
      for _, uv in ipairs(target.upvalues) do
        if uv.from_local ~= nil then uses[uv.from_local] = true end
      end
    end
  elseif op == "ADD" or op == "SUB" or op == "MUL" or op == "DIV" or op == "IDIV"
      or op == "MOD" or op == "POW" or op == "BAND" or op == "BOR" or op == "BXOR"
      or op == "SHL" or op == "SHR" or op == "CONCAT" then
    uses[instr.a] = true; uses[instr.b] = true; defs[instr.dst] = true
  elseif op == "UNM" or op == "BNOT" or op == "LEN" or op == "NOT" then
    uses[instr.a] = true; defs[instr.dst] = true
  elseif op == "EQ" or op == "LT" or op == "LE" then
    uses[instr.a] = true; uses[instr.b] = true; defs[instr.dst] = true
  elseif op == "JMPIF" or op == "JMPIFNOT" then
    uses[instr.cond] = true
  elseif op == "CALL" then
    use_range(uses, instr.base, instr.nargs, nslots)
    def_range(defs, instr.base, instr.nres, nslots)
  elseif op == "TAILCALL" then
    use_range(uses, instr.base, instr.nargs, nslots)
  elseif op == "RETURN" then
    use_range(uses, instr.base, instr.n, nslots)
  elseif op == "VARARG" then
    def_range(defs, instr.dst, instr.n, nslots)
  elseif op == "FORPREP" then
    uses[instr.base] = true; uses[instr.base + 1] = true; uses[instr.base + 2] = true
    defs[instr.base + 3] = true; defs[instr.base + 4] = true
  elseif op == "FORLOOP" then
    for s = instr.base, instr.base + 4 do uses[s] = true end
    defs[instr.base + 3] = true
  elseif op == "TBC" then
    uses[instr.slot] = true
  elseif op == "SCRUB" then
    -- writes nils into a dead temporary range; nothing is read
    for s = instr.base, instr.base + instr.count - 1 do defs[s] = true end
  end
end
M.effects = effects

local function successors(block)
  local out = {}
  if block.next then out[#out + 1] = block.next end
  for _, instr in ipairs(block.instrs) do
    if instr.target then out[#out + 1] = instr.target end
  end
  return out
end

-- Monotone fixed point. Propagate only to predecessor blocks when a block's
-- live-in set grows; a full reverse scan on every round revisits unrelated
-- CFG regions in large compiler modules.
local function liveness(blocks, info, succs)
  local t_live = profile.enabled() and profile.now() or nil
  local pred, work, queued = {}, {}, {}
  for _, b in ipairs(blocks) do
    for _, succ in ipairs(succs[b]) do
      local list = pred[succ]
      if not list then list = {}; pred[succ] = list end
      if not list[b] then list[#list + 1] = b; list[b] = true end
    end
  end
  -- Each block can have at most one pending entry. A circular queue keeps
  -- storage bounded by the number of blocks even when a cyclic CFG causes a
  -- block to be revisited many times; popped entries are cleared immediately.
  local capacity = #blocks
  local head, tail, pending = 1, 1, 0
  for i = #blocks, 1, -1 do
    local b = blocks[i]
    work[tail], queued[b] = b, true
    tail = tail % capacity + 1
    pending = pending + 1
  end
  while pending > 0 do
    local b = work[head]
    work[head] = nil
    head = head % capacity + 1
    pending = pending - 1
    queued[b] = nil
    local inf = info[b]
    local out = inf.live_out
    for _, succ in ipairs(succs[b]) do
      for k in pairs(info[succ].live_in) do out[k] = true end
    end
    local inn, changed_in = inf.live_in, false
    for k in pairs(inf.use) do
      if not inn[k] then inn[k], changed_in = true, true end
    end
    for k in pairs(out) do
      if not inf.def[k] and not inn[k] then inn[k], changed_in = true, true end
    end
    if changed_in then
      for _, p in ipairs(pred[b] or {}) do
        if not queued[p] then
          work[tail], queued[p] = p, true
          tail = tail % capacity + 1
          pending = pending + 1
        end
      end
    end
  end
  if t_live then profile.record("dce_liveness", profile.now() - t_live) end
end

function M.run_function(lowered, fn, byid)
  local removed_total = 0
  local blocks = fn.blocks
  local ranges = {}
  for _, rg in ipairs(fn.local_ranges or {}) do
    local list = ranges[rg.slot]
    if not list then list = {}; ranges[rg.slot] = list end
    list[#list + 1] = rg
  end
  local succs = {}
  for _, b in ipairs(blocks) do succs[b] = successors(b) end
  for _ = 1, 20 do
    local t_effects = profile.enabled() and profile.now() or nil
    local info = {}
    for _, b in ipairs(blocks) do
      local u, d = {}, {}
      for _, instr in ipairs(b.instrs) do effects(fn, instr, byid, u, d) end
      info[b] = { use = u, def = d, live_in = {}, live_out = {} }
    end
    if t_effects then profile.record("dce_effects", profile.now() - t_effects) end
    liveness(blocks, info, succs)

    local t_prune = profile.enabled() and profile.now() or nil
    local removed = 0
    local u, d = {}, {}
    for _, b in ipairs(blocks) do
      local live = {}
      for k in pairs(info[b].live_out) do live[k] = true end
      local keep = {}
      for i = #b.instrs, 1, -1 do
        local instr = b.instrs[i]
        for k in pairs(u) do u[k] = nil end
        for k in pairs(d) do d[k] = nil end
        effects(fn, instr, byid, u, d)
        local dead = next(d) ~= nil
        for k in pairs(d) do if live[k] then dead = false end end
        if dead and M.removable(instr, fn, ranges) then
          removed = removed + 1
        else
          keep[#keep + 1] = instr
          -- live_before = use U (live_after - def)
          for k in pairs(d) do live[k] = nil end
          for k in pairs(u) do live[k] = true end
        end
      end
      if #keep == 0 and #b.instrs > 0 then
        -- A block must not become empty: keep its first instruction.
        keep[1] = b.instrs[1]
        removed = removed - (#b.instrs - 1)
      end
      if #keep > 0 then
        for i = 1, math.floor(#keep / 2) do
          keep[i], keep[#keep - i + 1] = keep[#keep - i + 1], keep[i]
        end
        b.instrs = keep
      end
    end
    if t_prune then profile.record("dce_prune", profile.now() - t_prune) end
    removed_total = removed_total + removed
    if removed == 0 then break end
  end
  return removed_total
end

function M.run(lowered)
  local byid = {}
  for _, fn in ipairs(lowered.functions) do byid[fn.id] = fn end
  local removed = 0
  for _, fn in ipairs(lowered.functions) do
    removed = removed + M.run_function(lowered, fn, byid)
  end
  lowered.removed_instructions = removed
  return lowered
end

return M
