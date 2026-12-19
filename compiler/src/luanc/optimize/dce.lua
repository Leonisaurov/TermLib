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

local ir = require("luanc.ir.ir")
local types = require("luanc.analysis.types")

local M = {}

local PURE = {
  MOVE = true, LOADK = true, LOADNIL = true, NEWTABLE = true, GETUPVAL = true,
  GETCELL = true, NEWCELL = true, CLOSURE = true, NOT = true,
}

function M.removable(instr, fn)
  -- Clearing a slot releases a reference the GC can observe (weak
  -- tables, memory): never remove nil stores even when the slot is dead.
  if instr.op == "LOADNIL" then return false end
  if instr.op == "LOADK" then
    local c = fn and fn.consts[instr.k]
    return not (c and c.kind == "nil")
  end
  if PURE[instr.op] then return true end
  -- Proven integer operations cannot fail, allocate or run metamethods.
  return types.classify(instr) ~= nil
end

local function add(set, slot)
  if slot ~= nil then set[slot] = true end
end

-- Fills `uses` and `defs` of one instruction.
local function effects(fn, instr, byid, uses, defs)
  local op = instr.op
  local function use(v) add(uses, v) end
  local function def(v) add(defs, v) end
  local function use_range(from, count)
    if count == nil or count < 0 then
      for s = from, fn.nslots - 1 do uses[s] = true end
    else
      for s = from, from + count do uses[s] = true end
    end
  end
  local function def_range(from, count)
    if count == nil or count < 0 then
      for s = from, fn.nslots - 1 do defs[s] = true end
    else
      for s = from, from + count - 1 do defs[s] = true end
    end
  end

  if op == "MOVE" then use(instr.src); def(instr.dst)
  elseif op == "LOADK" or op == "LOADNIL" or op == "NEWTABLE" then def(instr.dst)
  elseif op == "GETTABLE" then use(instr.obj); use(instr.key); def(instr.dst)
  elseif op == "SETTABLE" then use(instr.table); use(instr.key); use(instr.value)
  elseif op == "GETFIELD" then use(instr.obj); def(instr.dst)
  elseif op == "SETFIELD" then use(instr.obj); use(instr.src)
  elseif op == "SETLIST" then
    use(instr.table)
    use_range(instr.base, instr.count)
  elseif op == "GETUPVAL" then def(instr.dst)
  elseif op == "SETUPVAL" then use(instr.src)
  elseif op == "NEWCELL" then
    def(instr.dst)
    if instr.src then use(instr.src) end
  elseif op == "GETCELL" then use(instr.cell); def(instr.dst)
  elseif op == "SETCELL" then use(instr.cell); use(instr.src)
  elseif op == "CLOSURE" then
    def(instr.dst)
    local target = byid[instr.fid]
    if target then
      for _, uv in ipairs(target.upvalues) do
        if uv.from_local ~= nil then use(uv.from_local) end
      end
    end
  elseif op == "ADD" or op == "SUB" or op == "MUL" or op == "DIV" or op == "IDIV"
      or op == "MOD" or op == "POW" or op == "BAND" or op == "BOR" or op == "BXOR"
      or op == "SHL" or op == "SHR" or op == "CONCAT" then
    use(instr.a); use(instr.b); def(instr.dst)
  elseif op == "UNM" or op == "BNOT" or op == "LEN" or op == "NOT" then
    use(instr.a); def(instr.dst)
  elseif op == "EQ" or op == "LT" or op == "LE" then
    use(instr.a); use(instr.b); def(instr.dst)
  elseif op == "JMPIF" or op == "JMPIFNOT" then
    use(instr.cond)
  elseif op == "CALL" then
    use_range(instr.base, instr.nargs)
    def_range(instr.base, instr.nres)
  elseif op == "TAILCALL" then
    use_range(instr.base, instr.nargs)
  elseif op == "RETURN" then
    use_range(instr.base, instr.n)
  elseif op == "VARARG" then
    def_range(instr.dst, instr.n)
  elseif op == "FORPREP" then
    use(instr.base); use(instr.base + 1); use(instr.base + 2)
    def(instr.base + 3); def(instr.base + 4)
  elseif op == "FORLOOP" then
    for s = instr.base, instr.base + 4 do uses[s] = true end
    def(instr.base + 3)
  elseif op == "TBC" then
    use(instr.slot)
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

local function same_set(a, b)
  for k in pairs(a) do if not b[k] then return false end end
  for k in pairs(b) do if not a[k] then return false end end
  return true
end

local function liveness(blocks, info)
  local changed = true
  while changed do
    changed = false
    for i = #blocks, 1, -1 do
      local inf = info[blocks[i]]
      local out = {}
      for _, succ in ipairs(successors(blocks[i])) do
        for k in pairs(info[succ].live_in) do out[k] = true end
      end
      local inn = {}
      for k in pairs(inf.use) do inn[k] = true end
      for k in pairs(out) do if not inf.def[k] then inn[k] = true end end
      if not same_set(out, inf.live_out) or not same_set(inn, inf.live_in) then
        inf.live_out, inf.live_in = out, inn
        changed = true
      end
    end
  end
end

function M.run_function(lowered, fn, byid)
  local removed_total = 0
  for _ = 1, 20 do
    local blocks = fn.blocks
    local info = {}
    for _, b in ipairs(blocks) do
      local u, d = {}, {}
      for _, instr in ipairs(b.instrs) do effects(fn, instr, byid, u, d) end
      info[b] = { use = u, def = d, live_in = {}, live_out = {} }
    end
    liveness(blocks, info)

    local removed = 0
    for _, b in ipairs(blocks) do
      local live = {}
      for k in pairs(info[b].live_out) do live[k] = true end
      local keep = {}
      for i = #b.instrs, 1, -1 do
        local instr = b.instrs[i]
        local u, d = {}, {}
        effects(fn, instr, byid, u, d)
        local dead = next(d) ~= nil
        for k in pairs(d) do if live[k] then dead = false end end
        if dead and M.removable(instr, fn) then
          removed = removed + 1
        else
          keep[#keep + 1] = instr
          -- live_in = use U (live_out - def), in that exact order
          local nextlive = {}
          for k in pairs(live) do if not d[k] then nextlive[k] = true end end
          for k in pairs(u) do nextlive[k] = true end
          live = nextlive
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
