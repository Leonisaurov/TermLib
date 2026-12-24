-- Lua 5.4 binary chunk -> LuaNC IR translation.
--
-- The bytecode is never executed by an interpreter: each instruction is
-- translated into LuaNC IR operations and then compiled to native code by
-- the direct x86-64 backend.  Used by the Native Dynamic loader for
-- precompiled chunks produced by PUC Lua 5.4 (undump.c format).

local ir = require("luanc.ir.ir")

local M = {}

local floor = math.floor
local char = string.char
local byte = string.byte

local function u32le(s, pos)
  local a, b, c, d = byte(s, pos, pos + 3)
  return a + b * 256 + c * 65536 + d * 16777216
end

local OPS = {
  "MOVE", "LOADI", "LOADF", "LOADK", "LOADKX", "LOADFALSE", "LFALSESKIP",
  "LOADTRUE", "LOADNIL", "GETUPVAL", "SETUPVAL", "GETTABUP", "GETTABLE",
  "GETI", "GETFIELD", "SETTABUP", "SETTABLE", "SETI", "SETFIELD",
  "NEWTABLE", "SELF", "ADDI", "ADDK", "SUBK", "MULK", "MODK", "POWK",
  "DIVK", "IDIVK", "BANDK", "BORK", "BXORK", "SHRI", "SHLI", "ADD", "SUB",
  "MUL", "MOD", "POW", "DIV", "IDIV", "BAND", "BOR", "BXOR", "SHL", "SHR",
  "MMBIN", "MMBINI", "MMBINK", "UNM", "BNOT", "NOT", "LEN", "CONCAT",
  "CLOSE", "TBC", "JMP", "EQ", "LT", "LE", "EQK", "EQI", "LTI", "LEI",
  "GTI", "GEI", "TEST", "TESTSET", "CALL", "TAILCALL", "RETURN", "RETURN0",
  "RETURN1", "FORLOOP", "FORPREP", "TFORPREP", "TFORCALL", "TFORLOOP",
  "SETLIST", "CLOSURE", "VARARG", "VARARGPREP", "EXTRAARG",
}

local OP = {}
for i, name in ipairs(OPS) do OP[name] = i - 1 end

local function decode(u)
  local op = u % 128
  local r = floor(u / 128)
  local A = r % 256; r = floor(r / 256)
  local k = r % 2; r = floor(r / 2)
  local B = r % 256; r = floor(r / 256)
  local C = r % 256
  local bx = floor(u / 32768) % 131072
  local rawax = floor(u / 128) % 33554432
  return {
    raw = u, opnum = op, op = OPS[op + 1] or ("OP" .. tostring(op)),
    A = A, B = B, C = C, k = k,
    Bx = bx, sBx = bx - 65535,
    Ax = rawax,
    sJ = rawax - 16777215,
    sB = B - 127, sC = C - 127,
  }
end

-- Parse the undump.c format.  Returns root proto, root upvalue count.
local function parse_chunk(data)
  local pos = 1
  local len = #data
  local function take(n)
    if pos + n - 1 > len then error("truncated chunk", 0) end
    local s = data:sub(pos, pos + n - 1)
    pos = pos + n
    return s
  end
  local function takeb()
    local b = byte(data, pos)
    if not b then error("truncated chunk", 0) end
    pos = pos + 1
    return b
  end
  local function load_unsized()
    local x = 0
    repeat
      local b = takeb()
      x = x * 128 + (b % 128)
    until b >= 128
    return x
  end
  local function load_string()
    local size = load_unsized()
    if size == 0 then return nil end
    local s = take(size - 1)
    return s
  end
  local function load_int()
    return load_unsized()
  end
  local function load_double()
    local bytes = take(8)
    return string.unpack("<d", bytes)
  end
  -- skip/validate header (runtime already checks the first 31 bytes)
  take(31)
  local root_nup = takeb()
  local depth = 0
  local function parse_func(parent_source)
    depth = depth + 1
    if depth > 200 then error("too many nested functions", 0) end
    local source = load_string()
    if source == nil then source = parent_source end
    local proto = {
      source = source,
      linedefined = load_int(),
      lastlinedefined = load_int(),
      numparams = takeb(),
      is_vararg = takeb(),
      maxstacksize = takeb(),
    }
    local ncode = load_int()
    local codestr = take(ncode * 4)
    proto.code = {}
    for i = 1, ncode do
      local u = u32le(codestr, (i - 1) * 4 + 1)
      proto.code[i] = decode(u)
    end
    local nk = load_int()
    proto.consts = {}
    for i = 1, nk do
      local tag = takeb()
      local kc
      if tag == 0 then kc = { kind = "nil" }
      elseif tag == 1 then kc = { kind = "bool", value = false }
      elseif tag == 17 then kc = { kind = "bool", value = true }
      elseif tag == 3 then
        local b = take(8)
        local hx = {}
        for j = 8, 1, -1 do hx[#hx + 1] = string.format("%02x", byte(b, j)) end
        kc = { kind = "int", text = "0x" .. table.concat(hx), value = 0 }
      elseif tag == 19 then
        local v = load_double()
        kc = { kind = "num", text = tostring(v), value = v }
      elseif tag == 4 or tag == 20 then
        kc = { kind = "str", value = load_string() or "" }
      else
        error("unknown constant tag " .. tostring(tag), 0)
      end
      proto.consts[i] = kc
    end
    local nup = load_int()
    proto.upvals = {}
    for i = 1, nup do
      local instack = takeb()
      local idx = takeb()
      local kind = takeb()
      proto.upvals[i] = { instack = instack, idx = idx, kind = kind }
    end
    local np = load_int()
    proto.protos = {}
    for i = 1, np do
      proto.protos[i] = parse_func(proto.source)
    end
    depth = depth - 1
    local nli = load_int()
    local li = take(nli)
    proto.lineinfo = {}
    for i = 1, nli do
      local b = byte(li, i)
      proto.lineinfo[i] = b >= 128 and (b - 256) or b
    end
    local nab = load_int()
    proto.absline = {}
    for i = 1, nab do
      proto.absline[i] = { pc = load_int(), line = load_int() }
    end
    local nlv = load_int()
    proto.locvars = {}
    for i = 1, nlv do
      local name = load_string()
      local startpc = load_int()
      local endpc = load_int()
      proto.locvars[i] = { name = name or "", startpc = startpc, endpc = endpc }
    end
    local nun = load_int()
    if nun ~= 0 then
      for i = 1, #proto.upvals do
        proto.upvals[i].name = load_string()
      end
    end
    return proto
  end
  local root = parse_func(nil)
  return root, root_nup
end

local function proto_line(proto, pc)
  local li = proto.lineinfo
  if not li or #li == 0 then return -1 end
  local basepc = -1
  local baseline = proto.linedefined
  local ab = proto.absline or {}
  if #ab > 0 and pc >= ab[1].pc then
    local idx = 1
    for i = 2, #ab do
      if ab[i].pc <= pc then idx = i else break end
    end
    basepc = ab[idx].pc
    baseline = ab[idx].line
  end
  local p = basepc + 1
  while p <= pc do
    local d = li[p + 1]
    if d and d ~= -128 then baseline = baseline + d end
    p = p + 1
  end
  return baseline
end

-- Walk the prototype tree, assign ids preorder (root id 0).
local function assign_ids(root)
  local fns = {}
  local p2id = {}
  local function walk(proto, parent_id)
    local id = #fns
    local fn = ir.new_function(id)
    fns[#fns + 1] = fn
    p2id[proto] = id
    fn.parent = parent_id
    fn.params = proto.numparams or 0
    fn.is_vararg = (proto.is_vararg or 0) ~= 0
    fn.nslots = 1
    fn.line = proto.linedefined or 0
    fn.lastline = proto.lastlinedefined or fn.line
    fn.source = proto.source or "=?"
    for i, kc in ipairs(proto.consts) do
      fn.consts[i] = kc
    end
    for i, uv in ipairs(proto.upvals) do
      local name = uv.name
      if name == nil then name = "(no name)" end
      if parent_id == nil then
        fn.upvalues[i] = { name = name, from_upvalue = 1 }
      elseif uv.instack ~= 0 then
        fn.upvalues[i] = { name = name, from_local = uv.idx }
      else
        fn.upvalues[i] = { name = name, from_upvalue = uv.idx + 1 }
      end
    end
    for _, child in ipairs(proto.protos or {}) do
      walk(child, id)
    end
  end
  walk(root, nil)
  return fns, p2id
end

local function const_key(entry)
  if entry.kind == "nil" then return "nil" end
  if entry.kind == "bool" then return "bool:" .. tostring(entry.value) end
  if entry.kind == "str" then return "str:" .. entry.value end
  if entry.kind == "int" then return "int:" .. entry.text end
  return "num:" .. tostring(entry.value)
end

local Builder = {}
Builder.__index = Builder

function Builder:new(proto, fn, fns, p2id, captured)
  local self = setmetatable({}, Builder)
  self.proto = proto
  self.fn = fn
  self.fns = fns
  self.p2id = p2id
  self.capturable = captured or {}
  -- Active boxing is maintained dynamically: a register is routed through
  -- a heap cell only while an open upvalue exists (from CLOSURE until the
  -- matching CLOSE), not for its static lifetime.
  self.boxed = {}
  self.maxreg = math.max(proto.maxstacksize or 0, (fn.params or 0) + 1, 1)
  self.persist_top = 0
  self.temp_top = 0
  self.max_slots = self.maxreg
  self.seq = 0
  self.cur_line = proto.linedefined or -1
  self.blocks = {}
  self.pcblock = {}
  self.skip = {}
  self.active_tbc = {}
  self.need_cells = false
  self.fn.has_cells = false
  for _ in pairs(self.capturable) do self.fn.has_cells = true end
  self.code = proto.code or {}
  self.ncode = #self.code
  self.constmap = {}
  for i, c in ipairs(fn.consts) do
    self.constmap[const_key(c)] = i
  end
  return self
end

function Builder:alloc_temp(n)
  n = n or 1
  local base = self.maxreg + self.persist_top + self.temp_top
  self.temp_top = self.temp_top + n
  if base + n > self.max_slots then self.max_slots = base + n end
  if base + n > ir.MAX_SLOTS then
    error("function needs too many registers", 0)
  end
  return base
end

function Builder:alloc_persist(n)
  local base = self.maxreg + self.persist_top
  self.persist_top = self.persist_top + n
  if base + n > self.max_slots then self.max_slots = base + n end
  if base + n > ir.MAX_SLOTS then
    error("function needs too many registers", 0)
  end
  return base
end

function Builder:release_persist(n)
  self.persist_top = self.persist_top - n
end

function Builder:emit(block, op, fields)
  fields = fields or {}
  fields.op = op
  fields.line = self.cur_line
  fields.seq = self.seq
  self.seq = self.seq + 1
  block.instrs[#block.instrs + 1] = fields
  return fields
end

function Builder:add_const(entry)
  local key = const_key(entry)
  local idx = self.constmap[key]
  if idx then return idx end
  idx = #self.fn.consts + 1
  self.fn.consts[idx] = entry
  self.constmap[key] = idx
  return idx
end

function Builder:const_slot(cidx0, block)
  local t = self:alloc_temp(1)
  self:emit(block, "LOADK", { dst = t, k = cidx0 + 1 })
  return t
end

function Builder:imm_int_slot(v, block)
  local idx = self:add_const({ kind = "int", text = tostring(v), value = v })
  local t = self:alloc_temp(1)
  self:emit(block, "LOADK", { dst = t, k = idx })
  return t
end

function Builder:imm_num_slot(v, block)
  local idx = self:add_const({ kind = "num", text = tostring(v), value = v })
  local t = self:alloc_temp(1)
  self:emit(block, "LOADK", { dst = t, k = idx })
  return t
end

function Builder:read_reg(r, block)
  if self.boxed[r] then
    local t = self:alloc_temp(1)
    self:emit(block, "GETCELL", { dst = t, cell = r })
    return t
  end
  return r
end

function Builder:write_reg(r, src, block)
  if self.boxed[r] then
    self:emit(block, "SETCELL", { cell = r, src = src })
  elseif r ~= src then
    self:emit(block, "MOVE", { dst = r, src = src })
  end
end

function Builder:dest_reg(r, block)
  if self.boxed[r] then return self:alloc_temp(1) end
  return r
end

-- Copy the current values of active boxed registers >= start into their
-- plain register slots, for instructions whose open register window is
-- read directly (open calls/returns/setlists) or that may be overwritten.
function Builder:sync_boxed_from(start, block)
  local regs = {}
  for r in pairs(self.boxed) do
    if r >= start then regs[#regs + 1] = r end
  end
  table.sort(regs)
  for _, r in ipairs(regs) do
    self:emit(block, "GETCELL", { dst = r, cell = r })
  end
end

function Builder:fk_reg(A, B, C, k, block)
  local a = self:read_reg(B, block)
  local b
  if k ~= 0 then b = self:const_slot(C, block)
  else b = self:read_reg(C, block) end
  return a, b
end

function Builder:op_reg(A, B, C, k, opname, block)
  local a, b = self:fk_reg(A, B, C, k, block)
  local out = self:dest_reg(A, block)
  self:emit(block, opname, { dst = out, a = a, b = b })
  self:write_reg(A, out, block)
end

function Builder:un_reg(A, B, opname, block)
  local b = self:read_reg(B, block)
  local out = self:dest_reg(A, block)
  self:emit(block, opname, { dst = out, a = b })
  self:write_reg(A, out, block)
end

function Builder:prep_blocks()
  local code = self.code
  local n = self.ncode
  local skip = {}
  for pc = 0, n - 1 do
    local ins = code[pc + 1]
    if ins.op == "MMBIN" or ins.op == "MMBINI" or ins.op == "MMBINK"
       or ins.op == "EXTRAARG" or ins.op == "VARARGPREP" then
      skip[pc] = true
    end
  end
  self.skip = skip
  local blocks = {}
  local pcblock = {}
  for pc = 0, n - 1 do
    if not skip[pc] then
      local b = ir.new_block(#blocks + 1)
      blocks[#blocks + 1] = b
      pcblock[pc] = b
    end
  end
  self.blocks = blocks
  self.pcblock = pcblock
  self.fn.blocks = blocks
end

function Builder:block_at(pc)
  if pc < 0 then pc = 0 end
  while pc < self.ncode and self.skip[pc] do pc = pc + 1 end
  local b = self.pcblock[pc]
  if not b then
    -- Synthetic return block for code falling off the end.
    b = self.fn._endblock
    if not b then
      b = ir.new_block(#self.blocks + 1)
      self.blocks[#self.blocks + 1] = b
      self.fn._endblock = b
      self.cur_synth = b
    end
  end
  return b
end

function Builder:ensure_block_contents()
  -- A synthetic end block is translated by translate_pc loop after normal
  -- pcs if needed.
end

function Builder:arith_const(A, B, C, block, opname)
  local a = self:read_reg(B, block)
  local b = self:const_slot(C, block)
  local out = self:dest_reg(A, block)
  self:emit(block, opname, { dst = out, a = a, b = b })
  self:write_reg(A, out, block)
end

function Builder:arith_imm(A, B, imm, block, opname)
  local a = self:read_reg(B, block)
  local b = self:imm_int_slot(imm, block)
  local out = self:dest_reg(A, block)
  self:emit(block, opname, { dst = out, a = a, b = b })
  self:write_reg(A, out, block)
end

function Builder:load_bool(A, val, block)
  local idx = self:add_const({ kind = "bool", value = val })
  local out = self:dest_reg(A, block)
  self:emit(block, "LOADK", { dst = out, k = idx })
  self:write_reg(A, out, block)
end

function Builder:test_cond(ins, block, skip_pc)
  -- Emits branch to skip_pc when the PUC test would skip the next jump.
  local skipb = self:block_at(skip_pc)
  local pc = skip_pc - 2
  return skipb
end

local ARITH_K = {
  ADDK = "ADD", SUBK = "SUB", MULK = "MUL", MODK = "MOD", POWK = "POW",
  DIVK = "DIV", IDIVK = "IDIV", BANDK = "BAND", BORK = "BOR",
  BXORK = "BXOR",
}
local ARITH_REG = {
  ADD = "ADD", SUB = "SUB", MUL = "MUL", MOD = "MOD", POW = "POW",
  DIV = "DIV", IDIV = "IDIV", BAND = "BAND", BOR = "BOR", BXOR = "BXOR",
  SHL = "SHL", SHR = "SHR",
}

function Builder:translate_pc(pc, block)
  local ins = self.code[pc + 1]
  local op = ins.op
  local A, B, C, k = ins.A, ins.B, ins.C, ins.k
  local proto = self.proto
  local fn = self.fn
  self.cur_line = proto_line(proto, pc)
  self.temp_top = 0

  -- Pre-actions (numeric loop control copy) at this pc.
  local pre = self.pre_actions and self.pre_actions[pc]
  if pre then
    for _, act in ipairs(pre) do act(self, block) end
  end

  local function set_next(pcnext)
    block.next = self:block_at(pcnext)
  end

  if op == "MOVE" then
    local src = self:read_reg(B, block)
    self:write_reg(A, src, block)
    set_next(pc + 1)
  elseif op == "LOADI" then
    local idx = self:add_const({ kind = "int", text = tostring(ins.sBx), value = ins.sBx })
    local out = self:dest_reg(A, block)
    self:emit(block, "LOADK", { dst = out, k = idx })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "LOADF" then
    local v = ins.sBx
    local idx = self:add_const({ kind = "num", text = tostring(v) .. ".0", value = v })
    local out = self:dest_reg(A, block)
    self:emit(block, "LOADK", { dst = out, k = idx })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "LOADK" then
    local out = self:dest_reg(A, block)
    self:emit(block, "LOADK", { dst = out, k = ins.Bx + 1 })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "LOADKX" then
    local extra = self.code[pc + 2]
    local ax = extra and extra.Ax or 0
    local out = self:dest_reg(A, block)
    self:emit(block, "LOADK", { dst = out, k = ax + 1 })
    self:write_reg(A, out, block)
    set_next(pc + 2)
  elseif op == "LOADFALSE" then
    self:load_bool(A, false, block)
    set_next(pc + 1)
  elseif op == "LOADTRUE" then
    self:load_bool(A, true, block)
    set_next(pc + 1)
  elseif op == "LFALSESKIP" then
    self:load_bool(A, false, block)
    block.next = self:block_at(pc + 2)
  elseif op == "LOADNIL" then
    for i = 0, B do
      local r = A + i
      if self.boxed[r] then
        local t = self:alloc_temp(1)
        self:emit(block, "LOADNIL", { dst = t })
        self:emit(block, "SETCELL", { cell = r, src = t })
      else
        self:emit(block, "LOADNIL", { dst = r })
      end
    end
    set_next(pc + 1)
  elseif op == "GETUPVAL" then
    local out = self:dest_reg(A, block)
    self:emit(block, "GETUPVAL", { dst = out, index = B + 1 })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "SETUPVAL" then
    local src = self:read_reg(A, block)
    self:emit(block, "SETUPVAL", { index = B + 1, src = src })
    set_next(pc + 1)
  elseif op == "GETTABUP" then
    local t = self:alloc_temp(1)
    self:emit(block, "GETUPVAL", { dst = t, index = B + 1 })
    local out = self:dest_reg(A, block)
    local kc = fn.consts[C + 1]
    if kc and kc.kind == "str" then
      self:emit(block, "GETFIELD", { dst = out, obj = t, k = C + 1 })
    else
      local key = self:const_slot(C, block)
      self:emit(block, "GETTABLE", { dst = out, obj = t, key = key })
    end
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "GETTABLE" then
    local a = self:read_reg(B, block)
    local b = self:read_reg(C, block)
    local out = self:dest_reg(A, block)
    self:emit(block, "GETTABLE", { dst = out, obj = a, key = b })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "GETI" then
    local a = self:read_reg(B, block)
    local key = self:imm_int_slot(C, block)
    local out = self:dest_reg(A, block)
    self:emit(block, "GETTABLE", { dst = out, obj = a, key = key })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "GETFIELD" then
    local a = self:read_reg(B, block)
    local out = self:dest_reg(A, block)
    self:emit(block, "GETFIELD", { dst = out, obj = a, k = C + 1 })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "SETTABUP" then
    local t = self:alloc_temp(1)
    self:emit(block, "GETUPVAL", { dst = t, index = A + 1 })
    local val
    if k ~= 0 then val = self:const_slot(C, block)
    else val = self:read_reg(C, block) end
    local kc = fn.consts[B + 1]
    if kc and kc.kind == "str" then
      self:emit(block, "SETFIELD", { obj = t, k = B + 1, src = val })
    else
      local key = self:const_slot(B, block)
      self:emit(block, "SETTABLE", { table = t, key = key, value = val })
    end
    set_next(pc + 1)
  elseif op == "SETTABLE" then
    local t = self:read_reg(A, block)
    local key = self:read_reg(B, block)
    local val
    if k ~= 0 then val = self:const_slot(C, block)
    else val = self:read_reg(C, block) end
    self:emit(block, "SETTABLE", { table = t, key = key, value = val })
    set_next(pc + 1)
  elseif op == "SETI" then
    local t = self:read_reg(A, block)
    local key = self:imm_int_slot(B, block)
    local val
    if k ~= 0 then val = self:const_slot(C, block)
    else val = self:read_reg(C, block) end
    self:emit(block, "SETTABLE", { table = t, key = key, value = val })
    set_next(pc + 1)
  elseif op == "SETFIELD" then
    local t = self:read_reg(A, block)
    local val
    if k ~= 0 then val = self:const_slot(C, block)
    else val = self:read_reg(C, block) end
    self:emit(block, "SETFIELD", { obj = t, k = B + 1, src = val })
    set_next(pc + 1)
  elseif op == "NEWTABLE" then
    local out = self:dest_reg(A, block)
    self:emit(block, "NEWTABLE", { dst = out })
    self:write_reg(A, out, block)
    set_next(pc + 2)
  elseif op == "SELF" then
    local obj = self:alloc_temp(1)
    local rb = self:read_reg(B, block)
    if rb ~= obj then self:emit(block, "MOVE", { dst = obj, src = rb }) end
    local key
    if k ~= 0 then
      key = self:const_slot(C, block)
    else
      local rk = self:read_reg(C, block)
      key = self:alloc_temp(1)
      self:emit(block, "MOVE", { dst = key, src = rk })
    end
    self:write_reg(A + 1, obj, block)
    local out = self:dest_reg(A, block)
    self:emit(block, "GETTABLE", { dst = out, obj = obj, key = key })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "ADDI" then
    self:arith_imm(A, B, ins.sC, block, "ADD")
    set_next(pc + 1)
  elseif ARITH_K[op] then
    self:arith_const(A, B, C, block, ARITH_K[op])
    set_next(pc + 1)
  elseif op == "SHRI" then
    local a = self:read_reg(B, block)
    local b = self:imm_int_slot(ins.sC, block)
    local out = self:dest_reg(A, block)
    self:emit(block, "SHR", { dst = out, a = a, b = b })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "SHLI" then
    local a = self:imm_int_slot(ins.sC, block)
    local b = self:read_reg(B, block)
    local out = self:dest_reg(A, block)
    self:emit(block, "SHL", { dst = out, a = a, b = b })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif ARITH_REG[op] then
    self:op_reg(A, B, C, k, ARITH_REG[op], block)
    set_next(pc + 1)
  elseif op == "UNM" then
    self:un_reg(A, B, "UNM", block); set_next(pc + 1)
  elseif op == "BNOT" then
    self:un_reg(A, B, "BNOT", block); set_next(pc + 1)
  elseif op == "NOT" then
    self:un_reg(A, B, "NOT", block); set_next(pc + 1)
  elseif op == "LEN" then
    self:un_reg(A, B, "LEN", block); set_next(pc + 1)
  elseif op == "CONCAT" then
    local n = B
    if n >= 2 then
      local acc = self:read_reg(A + n - 1, block)
      for i = n - 2, 0, -1 do
        local left = self:read_reg(A + i, block)
        local nt = self:alloc_temp(1)
        self:emit(block, "CONCAT", { dst = nt, a = left, b = acc })
        acc = nt
      end
      self:write_reg(A, acc, block)
    end
    set_next(pc + 1)
  elseif op == "CLOSE" then
    while #self.active_tbc > 0 and self.active_tbc[#self.active_tbc] >= A do
      self.active_tbc[#self.active_tbc] = nil
    end
    self:emit(block, "CLOSE", { level = #self.active_tbc })
    -- Close open upvalue cells at or above register A: the closure keeps
    -- the old cell's final value and the parent returns to a plain register.
    local regs = {}
    for r in pairs(self.boxed) do if r >= A then regs[#regs + 1] = r end end
    table.sort(regs)
    for _, r in ipairs(regs) do
      self:emit(block, "GETCELL", { dst = r, cell = r })
      self:emit(block, "SCRUBCELL", { slot = r })
      self.boxed[r] = nil
    end
    set_next(pc + 1)
  elseif op == "TBC" then
    self.active_tbc[#self.active_tbc + 1] = A
    self:emit(block, "TBC", { slot = A, iscell = self.boxed[A] and 1 or false })
    set_next(pc + 1)
  elseif op == "JMP" then
    local target = pc + 1 + ins.sJ
    self:emit(block, "JMP", { target = self:block_at(target) })
    block.next = nil
  elseif (op == "EQ" or op == "LT" or op == "LE") then
    local a = self:read_reg(A, block)
    local b = self:read_reg(B, block)
    local bs = self:alloc_temp(1)
    self:emit(block, op, { dst = bs, a = a, b = b })
    local skipb = self:block_at(pc + 2)
    if k ~= 0 then
      self:emit(block, "JMPIFNOT", { cond = bs, target = skipb })
    else
      self:emit(block, "JMPIF", { cond = bs, target = skipb })
    end
    set_next(pc + 1)
  elseif op == "EQK" then
    local a = self:read_reg(A, block)
    local b = self:const_slot(B, block)
    local bs = self:alloc_temp(1)
    self:emit(block, "EQ", { dst = bs, a = a, b = b })
    local skipb = self:block_at(pc + 2)
    if k ~= 0 then self:emit(block, "JMPIFNOT", { cond = bs, target = skipb })
    else self:emit(block, "JMPIF", { cond = bs, target = skipb }) end
    set_next(pc + 1)
  elseif op == "EQI" or op == "LTI" or op == "LEI" or op == "GTI" or op == "GEI" then
    local a = self:read_reg(A, block)
    local im = self:imm_int_slot(ins.sB, block)
    local bs = self:alloc_temp(1)
    if op == "EQI" then
      self:emit(block, "EQ", { dst = bs, a = a, b = im })
    elseif op == "LTI" then
      self:emit(block, "LT", { dst = bs, a = a, b = im })
    elseif op == "LEI" then
      self:emit(block, "LE", { dst = bs, a = a, b = im })
    elseif op == "GTI" then
      self:emit(block, "LT", { dst = bs, a = im, b = a })
    else
      self:emit(block, "LE", { dst = bs, a = im, b = a })
    end
    local skipb = self:block_at(pc + 2)
    if k ~= 0 then self:emit(block, "JMPIFNOT", { cond = bs, target = skipb })
    else self:emit(block, "JMPIF", { cond = bs, target = skipb }) end
    set_next(pc + 1)
  elseif op == "TEST" then
    local a = self:read_reg(A, block)
    local skipb = self:block_at(pc + 2)
    if k ~= 0 then self:emit(block, "JMPIFNOT", { cond = a, target = skipb })
    else self:emit(block, "JMPIF", { cond = a, target = skipb }) end
    set_next(pc + 1)
  elseif op == "TESTSET" then
    local b = self:read_reg(B, block)
    local skipb = self:block_at(pc + 2)
    if k ~= 0 then self:emit(block, "JMPIFNOT", { cond = b, target = skipb })
    else self:emit(block, "JMPIF", { cond = b, target = skipb }) end
    self:write_reg(A, b, block)
    set_next(pc + 1)
  elseif op == "CALL" then
    local nargs = B > 0 and (B - 1) or -1
    local nres = C > 0 and (C - 1) or -1
    local need_scratch = false
    if nargs == -1 or nres == -1 then
      -- Open windows must stay at their real register base.
      local r0 = A
      local r1 = (nres == -1) and (self.maxreg - 1) or (A + math.max(B, C))
      for r = r0, r1 do if self.boxed[r] then need_scratch = true end end
    else
      local last = math.max(A + B - 1, A + nres - 1)
      for r = A, last do if self.boxed[r] then need_scratch = true end end
    end
    if nargs == -1 or nres == -1 then
      need_scratch = false
      self:sync_boxed_from(A, block)
    end
    if need_scratch then
      local size = math.max(B, 1) + math.max(nres, 0) + 1
      local base = self:alloc_temp(size)
      local f = self:read_reg(A, block)
      self:emit(block, "MOVE", { dst = base, src = f })
      for i = 1, nargs do
        local v = self:read_reg(A + i, block)
        self:emit(block, "MOVE", { dst = base + i, src = v })
      end
      self:emit(block, "CALL", { base = base, nargs = nargs, nres = nres })
      for i = 0, nres - 1 do
        self:write_reg(A + i, base + i, block)
      end
    else
      self:emit(block, "CALL", { base = A, nargs = nargs, nres = nres })
      if nres == -1 then fn.needs_top = true end
    end
    if nargs == -1 then fn.needs_top = true end
    set_next(pc + 1)
  elseif op == "TAILCALL" then
    local nargs = B > 0 and (B - 1) or -1
    local need_scratch = false
    for r = A, A + math.max(B, 1) - 1 do
      if self.boxed[r] then need_scratch = true end
    end
    if nargs == -1 then self:sync_boxed_from(A, block) end
    if need_scratch and nargs >= 0 then
      local base = self:alloc_temp(B)
      local f = self:read_reg(A, block)
      self:emit(block, "MOVE", { dst = base, src = f })
      for i = 1, nargs do
        local v = self:read_reg(A + i, block)
        self:emit(block, "MOVE", { dst = base + i, src = v })
      end
      self:emit(block, "TAILCALL", { base = base, nargs = nargs })
    else
      self:emit(block, "TAILCALL", { base = A, nargs = nargs })
      if nargs == -1 then fn.needs_top = true end
    end
    block.next = nil
  elseif op == "RETURN" then
    if #self.active_tbc > 0 then
      self:emit(block, "CLOSE", { level = 0 })
      self.active_tbc = {}
    end
    local nres = B > 0 and (B - 1) or -1
    local need_scratch = false
    if nres >= 0 then
      for i = 0, nres - 1 do if self.boxed[A + i] then need_scratch = true end end
    else
      for r = A, self.maxreg - 1 do if self.boxed[r] then need_scratch = true end end
    end
    if nres == -1 then self:sync_boxed_from(A, block) end
    if need_scratch and nres >= 0 then
      local base = self:alloc_temp(math.max(nres, 1))
      for i = 0, nres - 1 do
        local v = self:read_reg(A + i, block)
        self:emit(block, "MOVE", { dst = base + i, src = v })
      end
      self:emit(block, "RETURN", { base = base, n = nres })
    else
      self:emit(block, "RETURN", { base = A, n = nres })
      if nres == -1 then fn.needs_top = true end
    end
    block.next = nil
  elseif op == "RETURN0" then
    if #self.active_tbc > 0 then
      self:emit(block, "CLOSE", { level = 0 })
      self.active_tbc = {}
    end
    self:emit(block, "RETURN", { base = 0, n = 0 })
    block.next = nil
  elseif op == "RETURN1" then
    if #self.active_tbc > 0 then
      self:emit(block, "CLOSE", { level = 0 })
      self.active_tbc = {}
    end
    if self.boxed[A] then
      local t = self:alloc_temp(1)
      local v = self:read_reg(A, block)
      self:emit(block, "MOVE", { dst = t, src = v })
      self:emit(block, "RETURN", { base = t, n = 1 })
    else
      self:emit(block, "RETURN", { base = A, n = 1 })
    end
    block.next = nil
  elseif op == "FORPREP" then
    if not self.loop_scratch then self.loop_scratch = {} end
    local scratch = self:alloc_persist(5)
    self.loop_scratch[A] = { base = scratch, body = pc + 1, loop_pc = nil }
    for i = 0, 2 do
      local v = self:read_reg(A + i, block)
      self:emit(block, "MOVE", { dst = scratch + i, src = v })
    end
    self:emit(block, "FORPREP", { base = scratch, target = self:block_at(pc + ins.Bx + 2) })
    set_next(pc + 1)
    -- Copy the control variable (scratch+3) into the user register at the
    -- start of every iteration.
    self.pre_actions = self.pre_actions or {}
    local body = pc + 1
    local list = self.pre_actions[body]
    if not list then list = {}; self.pre_actions[body] = list end
    list[#list + 1] = function(b, blk)
      -- Copy the control variable into its direct PUC register; a closure
      -- in the body will box it at its CLOSURE point if it captures it.
      b:emit(blk, "MOVE", { dst = A + 3, src = scratch + 3 })
    end
  elseif op == "FORLOOP" then
    local info = self.loop_scratch and self.loop_scratch[A]
    if not info then error("FORLOOP without FORPREP", 0) end
    self:emit(block, "FORLOOP", {
      base = info.base, target = self:block_at(pc + 1 - ins.Bx),
    })
    set_next(pc + 1)
    self.loop_scratch[A] = nil
    self:release_persist(5)
  elseif op == "TFORPREP" then
    self.active_tbc[#self.active_tbc + 1] = A + 3
    self:emit(block, "TBC", { slot = A + 3, iscell = self.boxed[A + 3] and 1 or false })
    block.next = self:block_at(pc + 1 + ins.Bx)
  elseif op == "TFORCALL" then
    local base = A + 4
    for i = 0, 2 do
      local v = self:read_reg(A + i, block)
      self:emit(block, "MOVE", { dst = base + i, src = v })
    end
    self:emit(block, "CALL", { base = base, nargs = 2, nres = C })
    set_next(pc + 1)
  elseif op == "TFORLOOP" then
    local nil_s = self:alloc_temp(1)
    self:emit(block, "LOADNIL", { dst = nil_s })
    local v = self:read_reg(A + 4, block)
    local eq_s = self:alloc_temp(1)
    self:emit(block, "EQ", { dst = eq_s, a = v, b = nil_s })
    self:emit(block, "JMPIF", { cond = eq_s, target = self:block_at(pc + 1) })
    self:write_reg(A + 2, v, block)
    self:emit(block, "JMP", { target = self:block_at(pc + 1 - ins.Bx) })
    block.next = nil
  elseif op == "SETLIST" then
    local count = B > 0 and B or -1
    if count == -1 then fn.needs_top = true end
    local start = C + 1
    if k ~= 0 then
      local extra = self.code[pc + 2]
      local ax = extra and extra.Ax or 0
      start = C + ax * 256 + 1
    end
    local table_r = self:read_reg(A, block)
    local base = A + 1
    local need_scratch = false
    if count >= 0 then
      for i = 0, count - 1 do if self.boxed[base + i] then need_scratch = true end end
    else
      for r = base, self.maxreg - 1 do if self.boxed[r] then need_scratch = true end end
      self:sync_boxed_from(base, block)
    end
    if need_scratch and count >= 0 then
      local sb = self:alloc_temp(count)
      for i = 0, count - 1 do
        local v = self:read_reg(base + i, block)
        self:emit(block, "MOVE", { dst = sb + i, src = v })
      end
      base = sb
    end
    self:emit(block, "SETLIST", {
      table = table_r, start = start, base = base, count = count,
    })
    set_next(pc + (k ~= 0 and 2 or 1))
  elseif op == "CLOSURE" then
    local child = proto.protos[ins.Bx + 1]
    if not child then error("CLOSURE bad proto index", 0) end
    local fid = self.p2id[child]
    local child_fn = self.fns[fid + 1]
    if child_fn then
      for _, uv in ipairs(child_fn.upvalues or {}) do
        local r = uv.from_local
        if r ~= nil and not self.boxed[r] then
          self:emit(block, "NEWCELL", { dst = r, src = r })
          self.boxed[r] = true
        end
      end
    end
    local out = self:dest_reg(A, block)
    self:emit(block, "CLOSURE", { dst = out, fid = fid })
    self:write_reg(A, out, block)
    set_next(pc + 1)
  elseif op == "VARARG" then
    local n = C > 0 and (C - 1) or -1
    if n >= 0 then
      local need_scratch = false
      for i = 0, n - 1 do if self.boxed[A + i] then need_scratch = true end end
      if need_scratch then
        local sb = self:alloc_temp(math.max(n, 1))
        self:emit(block, "VARARG", { dst = sb, n = n })
        for i = 0, n - 1 do self:write_reg(A + i, sb + i, block) end
      else
        if n > 0 then self:emit(block, "VARARG", { dst = A, n = n })
        else
          local t = self:alloc_temp(1)
          self:emit(block, "LOADNIL", { dst = t })
        end
      end
    else
      fn.needs_top = true
      self:emit(block, "VARARG", { dst = A, n = -1 })
    end
    set_next(pc + 1)
  elseif op == "VARARGPREP" then
    set_next(pc + 1)
  else
    error("unsupported PUC opcode " .. tostring(op), 0)
  end
end

function Builder:finish(first_pc)
  self.first_pc = first_pc
  self.pre_actions = self.pre_actions or {}
  for pc = 0, self.ncode - 1 do
    local block = self.pcblock[pc]
    if block then self:translate_pc(pc, block) end
  end
  if self.fn._endblock then
    local b = self.fn._endblock
    self.cur_line = self.proto.linedefined or -1
    self:emit(b, "RETURN", { base = 0, n = 0 })
    self.fn._endblock = nil
  end
  local nslots = math.max(self.max_slots, self.maxreg, 1)
  if nslots > ir.MAX_SLOTS then error("function needs too many registers", 0) end
  self.fn.nslots = nslots
  -- debug slot names: approximate from locvars (declaration order).
  local active = {}
  for _, lv in ipairs(self.proto.locvars or {}) do
    local reg = 0
    for _, other in ipairs(active) do
      if other.endpc > lv.startpc then reg = reg + 1 end
    end
    self.fn.slotnames[reg] = lv.name
    active[#active + 1] = lv
  end
end

-- Determine which registers of each proto are captured by its direct
-- children (only child upvalue descriptors say which parent registers
-- become open upvalues; the proto's own upvalues belong to its parent).
local function captured_regs(root)
  local captured = {}
  local function walk(proto)
    local set = {}
    for _, child in ipairs(proto.protos or {}) do
      for _, uv in ipairs(child.upvals or {}) do
        if uv.instack ~= 0 then set[uv.idx] = true end
      end
      walk(child)
    end
    captured[proto] = set
  end
  walk(root)
  return captured
end

local function total_error(e)
  return tostring(e)
end

function M.translate(data)
  local ok, root, root_nup = pcall(parse_chunk, data)
  if not ok then return nil, string.format("bad binary format (%s)", tostring(root)) end
  local result
  ok, result = pcall(function()
    local fns, p2id = assign_ids(root)
    local caps = captured_regs(root)
    for _, proto in ipairs((function()
      local list = {}
      local function collect(p)
        list[#list + 1] = p
        for _, c in ipairs(p.protos or {}) do collect(c) end
      end
      collect(root)
      return list
    end)()) do
      local id = p2id[proto]
      local fn = fns[id + 1]
      local set = caps[proto] or {}
      local b = Builder:new(proto, fn, fns, p2id, set)
      b:prep_blocks()
      local first_pc = 0
      while first_pc < b.ncode and b.skip[first_pc] do first_pc = first_pc + 1 end
      b:finish(first_pc)
    end
    -- Upvalue count of the root must match the dumped closure count.
    local rootfn = fns[1]
    if #rootfn.upvalues < root_nup then
      for i = #rootfn.upvalues + 1, root_nup do
        rootfn.upvalues[i] = { name = "(no name)", from_upvalue = 1 }
      end
    end
    return {
      source = rootfn.source or "=?",
      functions = fns,
      root = rootfn,
    }
  end)
  if not ok then return nil, total_error(result) end
  return result
end

return M
