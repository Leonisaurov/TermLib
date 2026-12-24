-- Second-generation local optimizations (NC5, -O2).
--
-- Two block-local passes:
--
--   * copy propagation: while a slot is an unmodified copy of another,
--     reads are rewritten to the source.  A MOVE that becomes a self-move
--     is deleted.
--   * common subexpression elimination: a pure computation (proven-integer
--     arithmetic/bitwise/comparison, upvalue reads) whose result slot has
--     not been touched since an identical computation reuses that earlier
--     result through a MOVE.
--
-- Nothing crosses a call boundary unsafely: an all-results call or vararg
-- drops every tracked expression, calls drop upvalue reads (a callee can
-- assign the upvalue), and any definition of a slot invalidates entries
-- that read or produce it.  No check is removed and no operation is
-- reordered, so observable behavior is unchanged.
local types = require("luanc.analysis.types")

local M = {}

-- Operations that are safe to compute once and reuse while their operands
-- are unchanged.  Arithmetic is included only when the type analysis
-- proved integers (no metamethod can run).
local PURE = {
  ADD = true, SUB = true, MUL = true, BAND = true, BOR = true, BXOR = true,
  SHL = true, SHR = true, UNM = true, BNOT = true, NOT = true,
  EQ = true, LT = true, LE = true, GETUPVAL = true,
}

local function operand_list(instr)
  if instr.a ~= nil and instr.b ~= nil then return { instr.a, instr.b } end
  if instr.a ~= nil then return { instr.a } end
  return {}
end

-- Slots written by an instruction (conservative for dynamic windows).
local function defined(instr)
  local out = {}
  local op = instr.op
  if op == "CALL" or op == "TAILCALL" then
    local n = instr.nres
    if n == nil or n < 0 then return nil end -- unknown range: invalidate all
    for s = instr.base, instr.base + n - 1 do out[#out + 1] = s end
  elseif op == "VARARG" then
    local n = instr.n
    if n == nil or n < 0 then return nil end
    for s = instr.dst, instr.dst + n - 1 do out[#out + 1] = s end
  elseif op == "FORPREP" or op == "FORLOOP" then
    for s = instr.base, instr.base + 4 do out[#out + 1] = s end
  elseif op == "SCRUB" then
    for s = instr.base, instr.base + instr.count - 1 do out[#out + 1] = s end
  elseif op == "CLOSE" or op == "TBC" or op == "JMP" or op == "JMPIF" or
         op == "JMPIFNOT" or op == "RETURN" or op == "SCRUBCELL" or op == "SETLIST" then
    -- no register defined (SETLIST writes a table, not a slot)
  else
    if instr.dst ~= nil then out[#out + 1] = instr.dst end
  end
  return out
end

local function pure_key(instr, canon)
  if not PURE[instr.op] then return nil end
  if instr.op ~= "GETUPVAL" and types.classify(instr) == nil then return nil end
  local ops = operand_list(instr)
  if #ops == 0 then return nil end
  local parts = {}
  for i, s in ipairs(ops) do parts[i] = canon(s) end
  return instr.op .. ":" .. table.concat(parts, ",")
end

local function run_block(fn, block, stats)
  local copy = {}
  local slotconst = {}
  local exprs = {}       -- list of { key, operands, result }
  local bykey = {}

  local function resolve(s)
    local seen = 0
    while copy[s] ~= nil and seen < 64 do s = copy[s]; seen = seen + 1 end
    return s
  end

  local function canon(s)
    local k = slotconst[s]
    if k ~= nil then return "K" .. k end
    return "S" .. s
  end

  local function invalidate(slot, raw)
    copy[slot] = nil
    slotconst[slot] = nil
    for t, src in pairs(copy) do if src == slot then copy[t] = nil end end
    for i = #exprs, 1, -1 do
      local e = exprs[i]
      local hit = e.result == slot
      -- Only non-constant operand slots identify a value that can change;
      -- a constant operand's canonical key (K<n>) stays valid after its
      -- temporary slot is reused for another value.  A statement-boundary
      -- SCRUB also retires expressions that read the scrubbed temporaries,
      -- even constants, so reuse never crosses a statement.
      if not hit then
        for _, opnd in ipairs(e.vars) do if opnd == slot then hit = true break end end
      end
      if not hit and raw then
        for _, opnd in ipairs(e.operands) do if opnd == slot then hit = true break end end
      end
      if hit then
        bykey[e.key] = nil
        table.remove(exprs, i)
      end
    end
  end

  local function drop_all()
    copy = {}
    slotconst = {}
    exprs = {}
    bykey = {}
  end

  local function drop_upvalues()
    for i = #exprs, 1, -1 do
      if exprs[i].key:sub(1, 8) == "GETUPVAL" then
        bykey[exprs[i].key] = nil
        table.remove(exprs, i)
      end
    end
  end

  for _, instr in ipairs(block.instrs) do
    local op = instr.op
    local defs = defined(instr)

    -- 1. rewrite reads through copies
    local function rw(s)
      local r = resolve(s)
      if r ~= s then stats.copy = stats.copy + 1 end
      return r
    end
    if instr.a ~= nil and op ~= "MOVE" then instr.a = rw(instr.a) end
    if instr.b ~= nil then instr.b = rw(instr.b) end
    if op == "MOVE" then instr.src = rw(instr.src) end

    -- 2. the expression this instruction computes, before any rewrite
    local key = pure_key(instr, canon)

    -- 3. Check reuse before definitions invalidate expressions: an
    --    earlier result is still live when only an operand slot is being
    --    overwritten by this computation (a lowered expression may reuse
    --    an operand temporary as its destination).  Reuse is only safe if
    --    this instruction does not overwrite the earlier result slot.
    local reuse
    if key and instr.dst ~= nil then
      local e = bykey[key]
      if e then
        local kills_result = false
        if defs ~= nil then
          for _, s in ipairs(defs) do
            if s == e.result then kills_result = true break end
          end
        end
        if not kills_result then reuse = e end
      end
    end

    -- 4. definitions kill copies and expressions first, so an instruction
    --    can never invalidate the very expression it is about to record
    if defs == nil then
      drop_all()
    else
      local raw = (op == "SCRUB")
      for _, s in ipairs(defs) do invalidate(s, raw) end
    end
    if op == "SETUPVAL" or op == "CALL" or op == "TAILCALL" then drop_upvalues() end

    -- 5. reuse an earlier identical pure computation, or record this one
    if reuse then
      instr.op = "MOVE"
      instr.src = reuse.result
      instr.a, instr.b = nil, nil
      op = "MOVE"
      stats.cse = stats.cse + 1
    elseif key and instr.dst ~= nil then
      local ops = operand_list(instr)
      local vars = {}
      for _, s in ipairs(ops) do
        if slotconst[s] == nil then vars[#vars + 1] = s end
      end
      local e = { key = key, operands = ops, vars = vars, result = instr.dst }
      exprs[#exprs + 1] = e
      bykey[key] = e
    end

    if op == "LOADK" then slotconst[instr.dst] = instr.k end
    if op == "MOVE" and instr.src ~= instr.dst then
      copy[instr.dst] = instr.src
    end
  end

  -- self-moves left by the rewrites are pure no-ops
  local out = {}
  for _, instr in ipairs(block.instrs) do
    if not (instr.op == "MOVE" and instr.src == instr.dst) then
      out[#out + 1] = instr
    end
  end
  block.instrs = out
end

function M.run_function(fn)
  local stats = { cse = 0, copy = 0 }
  for _, block in ipairs(fn.blocks) do
    run_block(fn, block, stats)
  end
  fn.optstats = stats
  return stats.cse + stats.copy
end

function M.run(lowered)
  local total = { cse = 0, copy = 0 }
  for _, fn in ipairs(lowered.functions) do
    M.run_function(fn)
    if fn.optstats then
      total.cse = total.cse + fn.optstats.cse
      total.copy = total.copy + fn.optstats.copy
    end
  end
  lowered.optstats = total
  return lowered
end

return M
