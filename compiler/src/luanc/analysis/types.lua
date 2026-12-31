-- Abstract type inference over the IR.
--
-- A forward dataflow analysis with a small lattice:
--   any > num > int, any > bool, any > str, any > table, any > func, any > nil
-- The result is advisory: it feeds --explain and future specializations.
-- It is never used to remove a runtime check that has not been proven.
--
-- Each function gets `fn.slottypes` (joined type per slot) and every block
-- keeps its computed `intypes` for inspection.

local M = {}

local function join(a, b)
  if a == nil then return b end
  if b == nil then return a end
  if a == b then return a end
  if (a == "int" and b == "num") or (a == "num" and b == "int") then return "num" end
  if a == "nil" then return b end
  if b == "nil" then return a end
  return "any"
end
M.join = join

local function tget(types, slot) return types[slot] or "any" end

local function const_type(c)
  if c.kind == "nil" then return "nil" end
  if c.kind == "bool" then return "bool" end
  if c.kind == "int" then return "int" end
  if c.kind == "num" then return "num" end
  if c.kind == "str" then return "str" end
  return "any"
end

local ARITH_RESULT = {
  ADD = true, SUB = true, MUL = true, IDIV = true, MOD = true,
  BAND = true, BOR = true, BXOR = true, SHL = true, SHR = true,
}
local FLOAT_ONLY = { DIV = true, POW = true }

local function transfer(fn, instr, types)
  local op = instr.op
  local dst = instr.dst
  if op == "LOADK" then
    types[dst] = const_type(fn.consts[instr.k])
  elseif op == "MOVE" then
    types[dst] = tget(types, instr.src)
  elseif op == "NEWTABLE" then
    types[dst] = "table"
  elseif op == "CLOSURE" then
    types[dst] = "func"
  elseif ARITH_RESULT[op] then
    local a, b = tget(types, instr.a), tget(types, instr.b)
    if a == "int" and b == "int" then types[dst] = "int"
    elseif (a == "int" or a == "num") and (b == "int" or b == "num") then types[dst] = "num"
    else types[dst] = "any" end
  elseif FLOAT_ONLY[op] then
    types[dst] = ((tget(types, instr.a) == "int" or tget(types, instr.a) == "num") and
                  (tget(types, instr.b) == "int" or tget(types, instr.b) == "num")) and "num" or "any"
  elseif op == "UNM" then
    local a = tget(types, instr.a)
    types[dst] = (a == "int" or a == "num") and a or "any"
  elseif op == "BNOT" then
    types[dst] = tget(types, instr.a) == "int" and "int" or "any"
  elseif op == "NOT" or op == "EQ" or op == "LT" or op == "LE" then
    types[dst] = "bool"
  elseif op == "LEN" then
    types[dst] = tget(types, instr.a) == "str" and "int" or "any"
  elseif op == "CONCAT" then
    local a, b = tget(types, instr.a), tget(types, instr.b)
    local function catable(x) return x == "str" or x == "int" or x == "num" end
    types[dst] = (catable(a) and catable(b)) and "str" or "any"
  elseif op == "VARARG" then
    if instr.n == -1 then
      for i = instr.dst, fn.nslots - 1 do types[i] = "any" end
    else
      types[instr.dst] = "any"
    end
  elseif op == "GETUPVAL" or op == "GETCELL" or op == "GETTABLE" or op == "GETFIELD" then
    types[dst] = "any"
  elseif op == "CALL" then
    for i = 0, 1 do types[instr.base + i] = "any" end
    -- A dynamic result count can write anywhere above base: nothing
    -- there keeps its old type.
    if instr.nres == -1 then
      for i = instr.base, fn.nslots - 1 do types[i] = "any" end
    else
      for i = instr.base, instr.base + instr.nres - 1 do types[i] = "any" end
    end
  elseif op == "NEWCELL" then
    -- The slot now holds a cell reference, not a value.
    types[instr.dst] = "any"
  elseif op == "FORPREP" or op == "FORLOOP" then
    types[instr.base + 3] = tget(types, instr.base)
    if op == "FORPREP" then types[instr.base + 4] = "any" end
  elseif op == "SCRUB" then
    for s = instr.base, instr.base + instr.count - 1 do types[s] = "nil" end
  elseif op == "SCRUBCELL" then
    -- the frame's cell entry is cleared; the register was already scrubbed
    types[instr.slot] = "any"
  end
end

-- Successors are structural: computed once per function, not once per
-- worklist visit (the analysis runs until a fixed point).
local function compute_successors(fn)
  local succ = {}
  for _, block in ipairs(fn.blocks) do
    local out = {}
    if block.next then out[#out + 1] = block.next end
    for _, instr in ipairs(block.instrs) do
      if instr.target then out[#out + 1] = instr.target end
    end
    succ[block] = out
  end
  return succ
end

local function join_into(target, types)
  for slot, ty in pairs(types) do
    target[slot] = join(target[slot], ty)
  end
end

function M.analyze_function(fn)
  for _, block in ipairs(fn.blocks) do
    block.intypes = nil
  end
  local successors = compute_successors(fn)
  local worklist = { fn.blocks[1] }
  local queued = { [fn.blocks[1]] = true }
  local head = 1
  fn.blocks[1].intypes = {}
  while head <= #worklist do
    local block = worklist[head]
    worklist[head] = nil
    head = head + 1
    queued[block] = nil
    local types = {}
    for k, v in pairs(block.intypes or {}) do types[k] = v end
    for _, instr in ipairs(block.instrs) do
      transfer(fn, instr, types)
    end
    block.outtypes = {}
    for k, v in pairs(types) do block.outtypes[k] = v end
    for _, succ in ipairs(successors[block]) do
      local changed = false
      local succtypes = succ.intypes or {}
      for slot, ty in pairs(types) do
        local old = succtypes[slot]
        local new = join(old, ty)
        if new ~= old then
          succtypes[slot] = new
          changed = true
        end
      end
      succ.intypes = succtypes
      if changed and not queued[succ] then
        queued[succ] = true
        worklist[#worklist + 1] = succ
      end
    end
  end
  local joined = {}
  for _, block in ipairs(fn.blocks) do
    if block.intypes then join_into(joined, block.intypes) end
    if block.outtypes then join_into(joined, block.outtypes) end
  end
  fn.slottypes = joined
  -- Per-instruction operand types at the fixed point: a later pass
  -- (specialization) can rely on them without redoing the dataflow.
  for _, block in ipairs(fn.blocks) do
    local types = {}
    for k, v in pairs(block.intypes or {}) do types[k] = v end
    for _, instr in ipairs(block.instrs) do
      local it = {}
      for _, field in ipairs({ "a", "b", "cond", "src", "dst" }) do
        local slot = instr[field]
        if type(slot) == "number" and types[slot] then it[field] = types[slot] end
      end
      instr.itypes = next(it) and it or nil
      transfer(fn, instr, types)
    end
  end
  return joined
end

function M.analyze(lowered)
  for _, fn in ipairs(lowered.functions) do
    M.analyze_function(fn)
  end
  return lowered
end

-- Classification shared by the C backend and --explain, so the report
-- always matches what the backend actually emits.  Returns the
-- specialization family and, when there is none, the reason.
local INT_ARITH = {
  ADD = true, SUB = true, MUL = true, MOD = true,
  BAND = true, BOR = true, BXOR = true, UNM = true,
}
local INT_CMP = { EQ = true, LT = true, LE = true }

-- Ops for which classification is meaningful (--explain counts these).
M.SPECIALIZABLE = {}
for k in pairs(INT_ARITH) do M.SPECIALIZABLE[k] = true end
for k in pairs(INT_CMP) do M.SPECIALIZABLE[k] = true end

function M.classify(instr)
  local it = instr.itypes or {}
  local int_operands = it.a == "int" and (instr.b == nil or it.b == "int")
  if INT_ARITH[instr.op] then
    if int_operands then return "int-arithmetic" end
    return nil, "operands not proven integer"
  end
  if INT_CMP[instr.op] then
    if int_operands then return "int-comparison" end
    return nil, "operands not proven integer"
  end
  return nil, "op has no specialization"
end

return M
