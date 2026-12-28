-- Experimental in-process evaluator for a deliberately small lowered-IR
-- subset. This runs inside the LuaNC compiler process, not in the generated
-- C runtime, and is not selected by Native Dynamic policy.
local M = {}
local unpack_values = table.unpack or unpack

local function fail(op)
  error("IR evaluator does not support " .. tostring(op), 0)
end

local function constant(c)
  if c.kind == "nil" then return nil end
  if c.kind == "bool" or c.kind == "int" or c.kind == "num" or c.kind == "str" then
    return c.value
  end
  fail("constant " .. tostring(c.kind))
end

local function truth(v) return v ~= nil and v ~= false end

local function number(v, op)
  if type(v) ~= "number" then error(op .. " expects numeric operands", 0) end
  return v
end

local function arithmetic(op, a, b)
  a, b = number(a, op), number(b, op)
  if op == "ADD" then return a + b end
  if op == "SUB" then return a - b end
  if op == "MUL" then return a * b end
  if op == "DIV" then return a / b end
  if op == "IDIV" then return math.floor(a / b) end
  if op == "MOD" then return a % b end
  if op == "POW" then return a ^ b end
  fail(op)
end

function M.run(lowered, env)
  assert(type(lowered) == "table" and type(lowered.functions) == "table", "expected lowered IR")
  if #lowered.functions ~= 1 then fail("nested functions") end
  local fn = lowered.functions[1]
  local blocks = {}
  for _, block in ipairs(fn.blocks or {}) do blocks[block.id] = block end
  local regs, block_id = { [0] = env or {} }, fn.blocks[1] and fn.blocks[1].id
  local steps = 0
  while block_id do
    steps = steps + 1
    if steps > 1000000 then error("IR evaluator step limit exceeded", 0) end
    local block = assert(blocks[block_id], "IR jump to unknown block " .. tostring(block_id))
    local jumped = false
    for _, ins in ipairs(block.instrs) do
      local op = ins.op
      if op == "LOADK" then regs[ins.dst] = constant(fn.consts[ins.k])
      elseif op == "MOVE" then regs[ins.dst] = regs[ins.src]
      elseif op == "ADD" or op == "SUB" or op == "MUL" or op == "DIV" or op == "IDIV" or op == "MOD" or op == "POW" then
        regs[ins.dst] = arithmetic(op, regs[ins.a], regs[ins.b])
      elseif op == "UNM" then regs[ins.dst] = -number(regs[ins.src], op)
      elseif op == "NOT" then regs[ins.dst] = not truth(regs[ins.src])
      elseif op == "EQ" then regs[ins.dst] = regs[ins.a] == regs[ins.b]
      elseif op == "LT" then regs[ins.dst] = regs[ins.a] < regs[ins.b]
      elseif op == "LE" then regs[ins.dst] = regs[ins.a] <= regs[ins.b]
      elseif op == "GETFIELD" and ins.obj == 0 then
        regs[ins.dst] = regs[0][constant(fn.consts[ins.k])]
      elseif op == "SETFIELD" and ins.obj == 0 then
        regs[0][constant(fn.consts[ins.k])] = regs[ins.src]
      elseif op == "JMP" then block_id = ins.target.id; jumped = true; break
      elseif op == "JMPIF" or op == "JMPIFNOT" then
        local take = truth(regs[ins.cond])
        if op == "JMPIFNOT" then take = not take end
        if take then block_id = ins.target.id; jumped = true; break end
      elseif op == "SCRUB" then
        for r = ins.base, ins.base + ins.count - 1 do regs[r] = nil end
      elseif op == "RETURN" then
        local out = { n = ins.n }
        for i = 1, ins.n do out[i] = regs[ins.base + i - 1] end
        return unpack_values(out, 1, out.n)
      else
        fail(op)
      end
    end
    if not jumped then
      if block.next then block_id = block.next.id else return end
    end
  end
end

return M
