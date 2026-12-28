-- Serialize the verified single-function IR subset consumed by the
-- experimental in-process runtime interpreter.
local M = {}

local OP = {
  LOADK=1, MOVE=2, ADD=3, SUB=4, MUL=5, DIV=6, IDIV=7, MOD=8,
  EQ=9, LT=10, LE=11, GETENV=12, SETENV=13, JMP=14,
  JMPIF=15, JMPIFNOT=16, SCRUB=17, RETURN=18, UNM=19,
  NEWTABLE=20, GETTABLE=21, SETTABLE=22, GETFIELD=23, SETFIELD=24, CALL=25,
  RETURNVARARGS=26, VARARGFIXED=27,
}

local function fail(message)
  error("LNCIR1: " .. message, 0)
end

local function norm_digits(s)
  if not s:match("^%d+$") then fail("invalid integer constant") end
  s = s:gsub("^0+", "")
  return s == "" and "0" or s
end

local function decimal_le(a, b)
  return #a < #b or (#a == #b and a <= b)
end

local function pack_i64(text)
  if type(text) ~= "string" then fail("integer constant has no exact decimal spelling") end
  local neg = text:sub(1, 1) == "-"
  local digits = norm_digits(neg and text:sub(2) or text)
  local limit = neg and "9223372036854775808" or "9223372036854775807"
  if not decimal_le(digits, limit) then fail("integer constant is outside signed 64-bit range") end
  local bytes = {}
  for i = 1, 8 do
    local carry, q = 0, {}
    for j = 1, #digits do
      local v = carry * 10 + tonumber(digits:sub(j, j))
      local d = math.floor(v / 256)
      carry = v - d * 256
      if #q > 0 or d > 0 then q[#q + 1] = tostring(d) end
    end
    digits = #q > 0 and table.concat(q) or "0"
    bytes[i] = carry
  end
  if digits ~= "0" then fail("integer constant packing overflow") end
  if neg and text ~= "-0" then
    local carry = 1
    for i = 1, 8 do
      local v = 255 - bytes[i] + carry
      bytes[i], carry = v % 256, math.floor(v / 256)
    end
  end
  local out = {}
  for i = 1, 8 do out[i] = string.char(bytes[i]) end
  return table.concat(out)
end

local function u16(v, field)
  if type(v) ~= "number" or v < 0 or v > 65535 or v ~= math.floor(v) then
    fail("invalid " .. field)
  end
  return v
end

function M.serialize(lowered)
  if type(lowered) ~= "table" or type(lowered.functions) ~= "table" or #lowered.functions ~= 1 then
    fail("nested or multiple functions are unsupported")
  end
  local fn = lowered.functions[1]
  local nregs = u16(fn.nslots, "register count")
  if nregs < 2 or nregs > 4096 then fail("register count is outside supported bounds") end
  if #fn.consts > 4096 then fail("too many constants") end

  local ins, pc_by_block, return_varargs, open_varargs = {}, {}, {}, {}
  -- Fixed-count top-level vararg reads have statically bounded register
  -- windows. Open results remain supported only as a direct open return.
  -- Fold the adjacent VARARG(-1)/RETURN(-1) pair into one runtime opcode so
  -- the interpreter can copy the incoming argument window without inventing
  -- general dynamic-top/register semantics.
  for _, block in ipairs(fn.blocks) do
    if pc_by_block[block.id] ~= nil then fail("duplicate block id") end
    for at, i in ipairs(block.instrs) do
      if i.op == "VARARG" then
        if i.n == -1 then
          local ret = block.instrs[at + 1]
          if not ret or ret.op ~= "RETURN" or ret.n ~= -1 or ret.base > i.dst then
            fail("open varargs are supported only as the final open return")
          end
          return_varargs[ret] = i
          open_varargs[i] = true
        elseif type(i.n) ~= "number" or i.n < 0 or i.n ~= math.floor(i.n) or i.n > 65535 then
          fail("fixed vararg result count is invalid")
        end
      elseif i.op == "RETURN" and i.n == -1 and not return_varargs[i] then
        local prev = block.instrs[at - 1]
        if not prev or prev.op ~= "VARARG" or prev.n ~= -1 or prev.dst < i.base then
          fail("variable-result return must forward the final varargs directly")
        end
        return_varargs[i] = prev
      end
    end
  end
  for _, block in ipairs(fn.blocks) do
    pc_by_block[block.id] = #ins
    for _, i in ipairs(block.instrs) do
      if not open_varargs[i] then ins[#ins + 1] = { ir = i, block = block } end
    end
  end
  if #ins == 0 or #ins > 65535 then fail("instruction count is outside supported bounds") end

  -- lnc_call reserves two words beyond function+arguments for the normal
  -- call window. Reserve that space in the serialized register window too.
  for _, rec in ipairs(ins) do
    local i = rec.ir
    if i.op == "CALL" then
      local base = u16(i.base, "call base")
      local nargs = u16(i.nargs, "call argument count")
      local nres = u16(i.nres, "call result count")
      if base == 0 or nargs > 16 or nres > 8 then fail("call arity is outside supported bounds") end
      if base + nargs + 2 > 4096 or base + nres > 4096 then fail("call register window is outside supported bounds") end
      nregs = math.max(nregs, base + nargs + 2, base + nres)
    end
  end
  if nregs > 4096 then fail("register count is outside supported bounds") end

  local chunks = { "LNCIR1\0\0", string.pack("<I2I2I4", nregs, #fn.consts, #ins) }
  for _, c in ipairs(fn.consts) do
    if c.kind == "nil" then chunks[#chunks + 1] = "\0"
    elseif c.kind == "bool" then chunks[#chunks + 1] = "\1" .. string.char(c.value and 1 or 0)
    elseif c.kind == "int" then chunks[#chunks + 1] = "\2" .. pack_i64(c.text)
    elseif c.kind == "num" then chunks[#chunks + 1] = "\3" .. string.pack("<d", c.value)
    elseif c.kind == "str" then
      if #c.value > 65535 then fail("string constant is too long") end
      chunks[#chunks + 1] = "\4" .. string.pack("<I2", #c.value) .. c.value
    else fail("unsupported constant kind " .. tostring(c.kind)) end
  end
  local first_ins = #table.concat(chunks)

  for _, rec in ipairs(ins) do
    local i, block = rec.ir, rec.block
    local op, x, y, z, imm = i.op, 0, 0, 0, 0
    if op == "LOADK" then x, imm = i.dst, i.k - 1
    elseif op == "MOVE" then x, y = i.dst, i.src
    elseif op == "ADD" or op == "SUB" or op == "MUL" or op == "DIV" or
           op == "IDIV" or op == "MOD" or op == "EQ" or op == "LT" or op == "LE" then
      x, y, z = i.dst, i.a, i.b
    elseif op == "UNM" then x, y = i.dst, i.src or i.a
    elseif op == "GETFIELD" and i.obj == 0 then x, imm, op = i.dst, i.k - 1, "GETENV"
    elseif op == "SETFIELD" and i.obj == 0 then x, imm, op = i.src, i.k - 1, "SETENV"
    elseif op == "NEWTABLE" then x = i.dst
    elseif op == "GETTABLE" then x, y, z = i.dst, i.obj, i.key
    elseif op == "SETTABLE" then x, y, z = i.table, i.key, i.value
    elseif op == "GETFIELD" then x, y, imm = i.dst, i.obj, i.k - 1
    elseif op == "SETFIELD" then x, y, imm = i.obj, i.src, i.k - 1
    elseif op == "CALL" then
      x, y, z = i.base, i.nargs, i.nres
      if y < 0 or z < 0 then fail("variable-arity calls are unsupported") end
    elseif op == "VARARG" then
      if i.n < 0 then fail("unsupported open vararg instruction") end
      x, imm, op = i.dst, i.n, "VARARGFIXED"
    elseif op == "JMP" then imm = pc_by_block[i.target.id]
    elseif op == "JMPIF" or op == "JMPIFNOT" then
      x = i.cond
      z = block.next and pc_by_block[block.next.id]
      imm = pc_by_block[i.target.id]
      if z == nil then fail("conditional branch has no fallthrough block") end
    elseif op == "SCRUB" then x, imm = i.base, i.count
    elseif op == "RETURN" then
      x = i.base
      if i.n == -1 then
        local va = return_varargs[i]
        if not va or va.dst < i.base then fail("invalid open vararg return") end
        y, op = va.dst - i.base, "RETURNVARARGS"
      else imm = i.n end
    else fail("unsupported opcode " .. tostring(op)) end
    local opcode = OP[op]
    if not opcode then fail("unsupported opcode " .. tostring(op)) end
    if type(imm) ~= "number" then fail("branch target is outside the function") end
    chunks[#chunks + 1] = string.char(opcode) .. string.pack("<I2I2I2I2",
      u16(x, "x operand"), u16(y, "y operand"), u16(z, "z operand"), u16(imm, "immediate"))
  end
  return table.concat(chunks), first_ins
end

return M
