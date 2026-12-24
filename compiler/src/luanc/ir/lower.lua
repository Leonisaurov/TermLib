-- AST -> IR lowering.
--
-- The IR is a slot-based CFG.  Locals keep the slots assigned by the
-- resolver; temporaries are allocated after them with a stack discipline
-- that is reset at every statement boundary (v1 does not reuse local
-- slots; see docs/limitations.md).
--
-- Multiple results follow the reference stack convention:
--   CALL base nargs nres   -- function at base, args after it, results
--                          -- overwrite base..base+nres-1
--   nres == -1 means "all results"; the backend then tracks `top`.
--   nargs == -1 means "arguments up to top".
--
-- Captured locals are boxed: their slot holds a lnc_upval cell created by
-- NEWCELL, reads/writes use GETCELL/SETCELL, and CLOSURE captures the cells.

local ir = require("luanc.ir.ir")
local diagnostics = require("luanc.frontend.diagnostics")

local M = {}

local ARITH = {
  ["+"] = "ADD", ["-"] = "SUB", ["*"] = "MUL", ["/"] = "DIV", ["//"] = "IDIV",
  ["%"] = "MOD", ["^"] = "POW", ["&"] = "BAND", ["|"] = "BOR", ["~"] = "BXOR",
  ["<<"] = "SHL", [">>"] = "SHR",
}

local Lowering = {}
Lowering.__index = Lowering

local function is_multi(node)
  return node.kind == "Call" or node.kind == "Vararg"
end

function Lowering:error(node, message)
  -- Without an explicit node, report the innermost expression being lowered:
  -- a register-limit diagnostic must still carry its line and column.
  node = node or self.current_node
  diagnostics.raise("semantic", self.source, node and node.line, node and node.col, message)
end

function Lowering:emit(op, fields)
  fields = fields or {}
  fields.op = op
  fields.line = fields.line or self.line
  -- Emission order: lets consumers map an instruction back to the locals
  -- that are in scope at that point (local_ranges).
  fields.seq = self.seq
  self.seq = self.seq + 1
  local block = self.current
  if not block then
    block = self:new_block()
    self.current = block
  end
  block.instrs[#block.instrs + 1] = fields
  if ir.is_terminator(op) then self.current = nil end
  return fields
end

function Lowering:new_block()
  local b = ir.new_block(#self.irfn.blocks + 1)
  self.irfn.blocks[#self.irfn.blocks + 1] = b
  return b
end

function Lowering:start(block)
  if self.current and self.current ~= block then
    -- The next block started is the fallthrough successor of the current
    -- unterminated block.
    self.current.next = block
  end
  self.current = block
end

function Lowering:ensure_block()
  if not self.current then self.current = self:new_block() end
  return self.current
end

-- Temporaries ---------------------------------------------------------

function Lowering:alloc(n)
  local base = self.temp_base + self.temp_top
  self.temp_top = self.temp_top + n
  if self.temp_top > self.max_temp then self.max_temp = self.temp_top end
  if base + n > ir.MAX_SLOTS then
    self:error(nil, "function or expression needs too many registers")
  end
  return base
end

function Lowering:ensure_slots(base, n)
  local needed = (base - self.temp_base) + n
  if needed > self.temp_top then
    self.temp_top = needed
    if self.temp_top > self.max_temp then self.max_temp = self.temp_top end
  end
  if base + n > ir.MAX_SLOTS then
    self:error(nil, "function or expression needs too many registers")
  end
end

-- Constants -----------------------------------------------------------

function Lowering:add_const(entry, key)
  local idx = #self.irfn.consts + 1
  self.irfn.consts[idx] = entry
  if key then self.irfn.constmap[key] = idx end
  return idx
end

function Lowering:const(entry)
  local key
  if entry.kind == "str" then
    return self:const_string(entry.value)
  elseif entry.kind == "int" then
    return self:const_int(entry.text, entry.value)
  elseif entry.kind == "num" then
    return self:const_num(entry.text, entry.value)
  elseif entry.kind == "bool" then
    return self:const_bool(entry.value)
  else
    return self:const_nil()
  end
end

function Lowering:const_nil()
  if self.const_nil_idx then return self.const_nil_idx end
  local idx = self:add_const({ kind = "nil" }, "nil:nil")
  self.const_nil_idx = idx
  return idx
end

function Lowering:const_bool(v)
  local existing = self.const_bools[v]
  if existing then return existing end
  local idx = self:add_const({ kind = "bool", value = v }, "bool:" .. tostring(v))
  self.const_bools[v] = idx
  return idx
end

function Lowering:const_int(text, value)
  local existing = self.const_ints[text]
  if existing then return existing end
  local idx = self:add_const({ kind = "int", text = text, value = value }, "int:" .. text)
  self.const_ints[text] = idx
  return idx
end

function Lowering:const_num(text, value)
  local existing = self.const_nums[text]
  if existing then return existing end
  local idx = self:add_const({ kind = "num", text = text, value = value }, "num:" .. text)
  self.const_nums[text] = idx
  return idx
end

function Lowering:const_string(s)
  local existing = self.const_strs[s]
  if existing then return existing end
  local idx = self:add_const({ kind = "str", value = s }, "str:" .. s)
  self.const_strs[s] = idx
  return idx
end

-- Upvalue / variable access -------------------------------------------

function Lowering:env_slot(binding, dst)
  -- Returns a slot holding the _ENV value for a global access.
  local env = binding.env
  if env.kind == "local" then
    if env.decl.captured then
      self:emit("GETCELL", { dst = dst, cell = env.decl.slot })
      return dst
    end
    return env.decl.slot
  else
    self:emit("GETUPVAL", { dst = dst, index = env.index })
    return dst
  end
end

function Lowering:read_name(node, dst)
  local b = node.binding
  if b.kind == "local" then
    local decl = b.decl
    self.last_name, self.last_what = decl.name, "local"
    if decl.captured then
      self:emit("GETCELL", { dst = dst, cell = decl.slot })
    else
      self:emit("MOVE", { dst = dst, src = decl.slot })
    end
  elseif b.kind == "upval" then
    self.last_name, self.last_what = b.upvalue.name, "upvalue"
    self:emit("GETUPVAL", { dst = dst, index = b.index })
  else
    local env = self:alloc(1)
    local es = self:env_slot(b, env)
    self.last_name, self.last_what = b.name, "global"
    self:emit("GETFIELD", { dst = dst, obj = es, k = self:const_string(b.name) })
  end
end

function Lowering:store_name(node, src)
  local b = node.binding
  if b.kind == "local" then
    local decl = b.decl
    if decl.captured then
      self:emit("SETCELL", { cell = decl.slot, src = src })
    else
      self:emit("MOVE", { dst = decl.slot, src = src })
    end
  elseif b.kind == "upval" then
    self:emit("SETUPVAL", { index = b.index, src = src })
  else
    local env = self:alloc(1)
    local es = self:env_slot(b, env)
    self:emit("SETFIELD", { obj = es, k = self:const_string(b.name), src = src })
  end
end

-- Expressions ---------------------------------------------------------

local BINOP_IR = {
  ["+"] = "ADD", ["-"] = "SUB", ["*"] = "MUL", ["/"] = "DIV", ["//"] = "IDIV",
  ["%"] = "MOD", ["^"] = "POW", ["&"] = "BAND", ["|"] = "BOR", ["~"] = "BXOR",
  ["<<"] = "SHL", [">>"] = "SHR", [".."] = "CONCAT",
  ["=="] = "EQ", ["<"] = "LT", ["<="] = "LE",
}
function Lowering:emit_binop(node, a, b, dst)
  local op = node.op
  if node.line then self.line = node.line end
  if op == ">" then
    self:emit("LT", { dst = dst, a = b, b = a })
  elseif op == ">=" then
    self:emit("LE", { dst = dst, a = b, b = a })
  elseif op == "~=" then
    self:emit("EQ", { dst = dst, a = a, b = b })
    self:emit("NOT", { dst = dst, a = dst })
  else
    local ir_op = BINOP_IR[op]
    if not ir_op then
      self:error(node, "unsupported binary operator '" .. op .. "'")
    end
    self:emit(ir_op, { dst = dst, a = a, b = b })
  end
end

-- Lower `node` so that its single value lands exactly in slot `dst`.
function Lowering:lower_into(node, dst)
  if node.line then self.line = node.line end
  self.current_node = node
  local kind = node.kind
  self.last_name, self.last_what = nil, nil
  if kind == "BinOp" then
    if node.op == "and" or node.op == "or" then
      self:lower_andor(node, dst)
    elseif dst >= self.temp_base then
      -- Temporary destinations are not observable by Lua code: lower the
      -- left operand directly into dst and reuse it as the accumulator,
      -- restoring operand temporaries after the operation.  This keeps a
      -- long left-associative expression at O(1) temporaries instead of
      -- O(length) (the reference's register reuse).
      local save = self.temp_top
      self:lower_into(node.lhs, dst)
      local b = self:lower_expr(node.rhs)
      self:emit_binop(node, dst, b, dst)
      self.temp_top = save
    else
      local a = self:lower_expr(node.lhs)
      local b = self:lower_expr(node.rhs)
      self:emit_binop(node, a, b, dst)
    end
  elseif kind == "Name" then
    self:read_name(node, dst)
  elseif kind == "Nil" then
    self:emit("LOADK", { dst = dst, k = self:const_nil() })
  elseif kind == "Number" then
    local v = node.value
    local k = v.kind == "int" and self:const_int(v.text, v.value) or self:const_num(v.text, v.value)
    self:emit("LOADK", { dst = dst, k = k })
  elseif kind == "True" or kind == "False" then
    self:emit("LOADK", { dst = dst, k = self:const_bool(kind == "True") })
  elseif kind == "Paren" then
    self:lower_into(node.expr, dst)
  elseif kind == "UnOp" then
    if dst >= self.temp_base then
      local save = self.temp_top
      self:lower_into(node.expr, dst)
      if node.line then self.line = node.line end
      if node.op == "-" then
        self:emit("UNM", { dst = dst, a = dst })
      elseif node.op == "not" then
        self:emit("NOT", { dst = dst, a = dst })
      elseif node.op == "#" then
        self:emit("LEN", { dst = dst, a = dst })
      elseif node.op == "~" then
        self:emit("BNOT", { dst = dst, a = dst })
      else
        self:error(node, "unsupported unary operator '" .. node.op .. "'")
      end
      self.temp_top = save
    else
      local a = self:lower_expr(node.expr)
      if node.line then self.line = node.line end
      if node.op == "-" then
        self:emit("UNM", { dst = dst, a = a })
      elseif node.op == "not" then
        self:emit("NOT", { dst = dst, a = a })
      elseif node.op == "#" then
        self:emit("LEN", { dst = dst, a = a })
      elseif node.op == "~" then
        self:emit("BNOT", { dst = dst, a = a })
      else
        self:error(node, "unsupported unary operator '" .. node.op .. "'")
      end
    end
  elseif kind == "String" then
    self:emit("LOADK", { dst = dst, k = self:const_string(node.value) })
  elseif kind == "Index" then
    local obj = self:lower_expr(node.obj)
    if node.key.kind == "String" then
      self:emit("GETFIELD", { dst = dst, obj = obj, k = self:const_string(node.key.value) })
      self.last_name, self.last_what = node.key.value, "field"
    else
      local key = self:lower_expr(node.key)
      self:emit("GETTABLE", { dst = dst, obj = obj, key = key })
    end
  elseif kind == "Call" then
    self:ensure_slots(dst, 1)
    self:lower_call(node, dst, 1)
  elseif kind == "Function" then
    self:emit("CLOSURE", { dst = dst, fid = node.info.id })
  elseif kind == "Table" then
    self:lower_table(node, dst)
  elseif kind == "Vararg" then
    self:emit("VARARG", { dst = dst, n = 1 })
  else
    self:error(node, "cannot lower expression kind '" .. tostring(kind) .. "'")
  end
end

function Lowering:lower_andor(node, dst)
  local endb = self:new_block()
  self:lower_into(node.lhs, dst)
  if node.op == "and" then
    self:emit("JMPIFNOT", { cond = dst, target = endb })
  else
    self:emit("JMPIF", { cond = dst, target = endb })
  end
  self:start(self:new_block())
  self:lower_into(node.rhs, dst)
  self:start(endb)
  -- The reference compiles `a and b` / `a or b` through TESTSET, and its
  -- error-name algorithm does not look through it: the merged value has no
  -- name.  Record the register so the backend's origin pass clears it.
  endb.opaque = endb.opaque or {}
  endb.opaque[dst] = true
end

function Lowering:lower_expr(node)
  local dst = self:alloc(1)
  self:lower_into(node, dst)
  return dst
end

-- Lower a multi-value expression at `base` requesting `nres` results.
function Lowering:lower_multi_at(node, base, nres)
  if node.kind == "Call" then
    self:lower_call(node, base, nres)
  elseif node.kind == "Vararg" then
    self:ensure_slots(base, nres >= 0 and nres or 1)
    self:emit("VARARG", { dst = base, n = nres })
    if nres == -1 then self.irfn.needs_top = true end
  else
    self:lower_into(node, base)
    if nres > 1 then
      self:ensure_slots(base, nres)
      for i = 1, nres - 1 do
        self:emit("LOADK", { dst = base + i, k = self:const_nil() })
      end
    end
  end
end

-- Lower `exprs` into exactly `nwant` consecutive slots starting at `base`.
function Lowering:lower_explist_fixed(exprs, nwant, base)
  self:ensure_slots(base, nwant)
  for i = 1, nwant do
    local e = exprs[i]
    if not e then
      self:emit("LOADK", { dst = base + i - 1, k = self:const_nil() })
    elseif i < #exprs then
      self:lower_into(e, base + i - 1)
    else
      local remaining = nwant - i + 1
      if remaining > 1 and is_multi(e) then
        self:lower_multi_at(e, base + i - 1, remaining)
      else
        self:lower_into(e, base + i - 1)
        for j = 1, remaining - 1 do
          self:emit("LOADK", { dst = base + i - 1 + j, k = self:const_nil() })
        end
      end
      break
    end
  end
  for i = nwant + 1, #exprs do
    -- Discarded expressions are still evaluated for their effects.
    local e = exprs[i]
    local scratch = self:alloc(1)
    if is_multi(e) then
      self:lower_multi_at(e, scratch, 0)
    else
      self:lower_into(e, scratch)
    end
  end
end

function Lowering:lower_call(node, base, nres, op)
  op = op or "CALL"
  local nargs = 0
  self:ensure_slots(base, 1)
  local cname, cwhat
  if node.method then
    local obj = self:lower_expr(node.callee)
    -- `method` marks the lookup so error details say method 'x', not
    -- field 'x' (the reference's OP_SELF).
    self:emit("GETFIELD", { dst = base, obj = obj, k = self:const_string(node.method),
                            method = true })
    cname, cwhat = node.method, "method"
    self:ensure_slots(base + 1, 1)
    self:emit("MOVE", { dst = base + 1, src = obj })
    nargs = 1
    local argstart = base + 2
    self:ensure_slots(argstart, #node.args)
    for i, a in ipairs(node.args) do
      if i < #node.args then
        self:lower_into(a, argstart + i - 1)
        nargs = nargs + 1
      elseif is_multi(a) then
        self:lower_multi_at(a, argstart + i - 1, -1)
        nargs = -1
      else
        self:lower_into(a, argstart + i - 1)
        nargs = nargs + 1
      end
    end
  else
    self:lower_into(node.callee, base)
    cname, cwhat = self.last_name, self.last_what
    local argstart = base + 1
    self:ensure_slots(argstart, #node.args)
    for i, a in ipairs(node.args) do
      if i < #node.args then
        self:lower_into(a, argstart + i - 1)
        nargs = nargs + 1
      elseif is_multi(a) then
        self:lower_multi_at(a, argstart + i - 1, -1)
        nargs = -1
      else
        self:lower_into(a, argstart + i - 1)
        nargs = nargs + 1
      end
    end
  end
  if nargs == -1 then self.irfn.needs_top = true end
  if nres == -1 and op == "CALL" then self.irfn.needs_top = true end
  local info = { base = base, nargs = nargs, nres = nres }
  -- how debug.getinfo(1, "n") names the callee in its frame; a Lua call in
  -- tail position loses the name (its frame replaces this one) while a C
  -- function in tail position gets a frame of its own and keeps it (the
  -- runtime decides by the callee kind via S->calltail).
  if (op == "CALL" or op == "TAILCALL") and cname then
    info.callname, info.callwhat = cname, cwhat
  end
  -- The call instruction (and errors raised by calling a non-function)
  -- carries the call expression's own line, not the last argument's.
  if node.line then self.line = node.line end
  self:emit(op, info)
end

-- Lua's own table constructor flushes fields in batches (LFIELDS_PER_FLUSH,
-- 50): keeping every positional element live at once would hit the slot
-- limit on large literal tables (TermLib's wcwidth/unicode tables do).
local TABLE_BATCH = 50

function Lowering:lower_table(node, dst)
  self:emit("NEWTABLE", { dst = dst })
  local start = 1
  local run = {}

  local function is_last(item) return item == node.items[#node.items] end

  local function flush(is_final)
    if #run == 0 then return end
    local n = #run
    local base = self:alloc(n)
    self:ensure_slots(base, n)
    local multi = false
    for i = 1, n do
      local e = run[i].value
      if i < n then
        self:lower_into(e, base + i - 1)
      elseif is_final and is_multi(e) then
        self:lower_multi_at(e, base + n - 1, -1)
        self.irfn.needs_top = true
        multi = true
      else
        self:lower_into(e, base + n - 1)
      end
    end
    if multi then
      self:emit("SETLIST", { table = dst, base = base, count = -1, start = start })
    else
      self:emit("SETLIST", { table = dst, base = base, count = n, start = start })
      start = start + n
    end
    run = {}
    -- The batch slots are dead once SETLIST consumed them; releasing them
    -- here is what bounds a large constructor to one batch at a time.
    self.temp_top = self.temp_top - n
  end

  for _, item in ipairs(node.items) do
    if item.kind == "pos" then
      run[#run + 1] = item
      if #run >= TABLE_BATCH and not is_last(item) then flush(false) end
    else
      flush(false)
      if item.kind == "keyed" then
        local k = self:lower_expr(item.key)
        local v = self:lower_expr(item.value)
        self:emit("SETTABLE", { table = dst, key = k, value = v })
      else
        local k = self:const_string(item.name)
        local v = self:lower_expr(item.value)
        self:emit("SETFIELD", { obj = dst, k = k, src = v })
      end
    end
  end
  flush(true)
end

-- Statements ----------------------------------------------------------

function Lowering:lower_local(stat)
  local n = #stat.names
  local exprs = stat.exprs or {}
  -- New locals are not visible in their own initializers, and resolver
  -- slots never alias an active local.  When every name has its own
  -- single-result initializer, evaluate straight into the local slots:
  -- this avoids a 200-slot temporary window for large local lists (the
  -- reference allocates no extra registers either).
  local direct = (#exprs == n and n > 0)
  if direct then
    -- A direct store into a local slot is only safe for expressions whose
    -- lowering never uses the destination as a call/base window or lowers
    -- subexpressions directly into it (a call window would overwrite
    -- neighbouring locals/temporaries; and/or lowers both sides into dst).
    local function safe(e)
      local k = e.kind
      if k == "Call" then return false end
      if k == "BinOp" and (e.op == "and" or e.op == "or") then return false end
      if k == "Paren" then return safe(e.expr) end
      return true
    end
    for i = 1, n do
      if is_multi(exprs[i]) or not safe(exprs[i]) then direct = false; break end
    end
  end
  if direct then
    for i = 1, n do
      self:lower_into(exprs[i], stat.names[i].decl.slot)
    end
  else
    local base = self:alloc(n)
    self:ensure_slots(base, n)
    self:lower_explist_fixed(exprs, n, base)
    for i = 1, n do
      local spec = stat.names[i]
      local decl = spec.decl
      local val = base + i - 1
      if decl.captured then
        self:emit("NEWCELL", { dst = decl.slot, src = val })
      else
        self:emit("MOVE", { dst = decl.slot, src = val })
      end
    end
  end
  for i, spec in ipairs(stat.names) do
    local decl = spec.decl
    if direct and decl.captured then
      self:emit("NEWCELL", { dst = decl.slot, src = decl.slot })
    end
    self:declare_local(spec)
    if spec.attrib == "close" then
      self:emit("TBC", { slot = decl.slot, iscell = decl.captured })
    end
  end
end

function Lowering:declare_local(spec)
  self.local_count = self.local_count + 1
  self.local_names[#self.local_names + 1] = spec.name
  -- The live range of the local in emission order: a slot can be reused by
  -- a later declaration, and debug names must follow the scope, not the
  -- last declaration that used the slot.
  local range = { slot = spec.decl.slot, name = spec.name, start_seq = self.seq }
  self.irfn.local_ranges[#self.irfn.local_ranges + 1] = range
  self.local_slots[#self.local_slots + 1] =
    { slot = spec.decl.slot, captured = spec.decl.captured, range = range }
  if spec.attrib == "close" then
    self.close_stack[#self.close_stack + 1] = { slot = spec.decl.slot, depth = #self.label_scopes }
  end
end

function Lowering:lower_local_function(stat)
  local decl = stat.decl
  if decl.captured then
    self:emit("NEWCELL", { dst = decl.slot })
    local tmp = self:alloc(1)
    self:emit("CLOSURE", { dst = tmp, fid = stat.func.info.id })
    self:emit("SETCELL", { cell = decl.slot, src = tmp })
  else
    self:emit("CLOSURE", { dst = decl.slot, fid = stat.func.info.id })
  end
  self:declare_local({ name = stat.name, decl = decl })
end

function Lowering:lower_function_stat(stat)
  local target = stat.target
  local obj, key
  if target.kind == "Name" then
    -- function f() ... end
    local tmp = self:alloc(1)
    self:emit("CLOSURE", { dst = tmp, fid = stat.func.info.id })
    self:store_name(target, tmp)
    return
  end
  obj = self:lower_expr(target.obj)
  local val = self:alloc(1)
  self:emit("CLOSURE", { dst = val, fid = stat.func.info.id })
  if target.key.kind == "String" then
    self:emit("SETFIELD", { obj = obj, k = self:const_string(target.key.value), src = val })
  else
    key = self:lower_expr(target.key)
    self:emit("SETTABLE", { table = obj, key = key, value = val })
  end
end

function Lowering:lower_assign(stat)
  local n = #stat.targets
  local prepared = {}
  for i, target in ipairs(stat.targets) do
    if target.kind == "Name" then
      prepared[i] = { kind = "name", node = target }
    else
      local obj = self:lower_expr(target.obj)
      local key
      if target.key.kind == "String" then
        key = self:const_string(target.key.value)
        prepared[i] = { kind = "field", obj = obj, k = key }
      else
        key = self:lower_expr(target.key)
        prepared[i] = { kind = "index", obj = obj, key = key }
      end
    end
  end
  local base = self:alloc(n)
  self:ensure_slots(base, n)
  self:lower_explist_fixed(stat.exprs, n, base)
  -- The reference implementation stores targets right-to-left.
  for i = n, 1, -1 do
    local target = prepared[i]
    local val = base + i - 1
    if target.kind == "name" then
      self:store_name(target.node, val)
    elseif target.kind == "field" then
      self:emit("SETFIELD", { obj = target.obj, k = target.k, src = val })
    else
      self:emit("SETTABLE", { table = target.obj, key = target.key, value = val })
    end
  end
end

function Lowering:lower_call_stat(stat)
  local base = self:alloc(1)
  self:ensure_slots(base, 1)
  self:lower_call(stat.call, base, 0)
end

function Lowering:lower_if(stat)
  local endb = self:new_block()
  local nclauses = #stat.clauses
  for i, clause in ipairs(stat.clauses) do
    local cond = self:lower_expr(clause.cond)
    local thenb = self:new_block()
    local nextb = self:new_block()
    self:emit("JMPIFNOT", { cond = cond, target = nextb })
    self:start(thenb)
    self:scrub_temp(cond)
    self:lower_block(clause.block)
    if self.current then self:emit("JMP", { target = endb }) end
    self:start(nextb)
  end
  if stat.elseblock then
    self:lower_block(stat.elseblock)
  end
  if self.current then self:emit("JMP", { target = endb }) end
  self:start(endb)
end

-- A dead temporary that still holds a reference keeps it reachable (the
-- GC scans the whole static frame): clear it before a block that may
-- allocate, or a weak table would never lose its value.  Locals live below
-- temp_base and are never scrubbed.
function Lowering:scrub_temp(reg)
  if reg and reg >= self.temp_base then
    self:emit("SCRUB", { base = reg, count = 1 })
  end
end

function Lowering:lower_while(stat)
  local condb = self:new_block()
  local bodyb = self:new_block()
  local exitb = self:new_block()
  self:emit("JMP", { target = condb })
  self:start(condb)
  local cond = self:lower_expr(stat.cond)
  self:emit("JMPIFNOT", { cond = cond, target = exitb })
  self:start(bodyb)
  self:scrub_temp(cond)
  self.loops[#self.loops + 1] = { breakb = exitb, close_base = #self.close_stack }
  self:lower_block(stat.block)
  self.loops[#self.loops] = nil
  if self.current then self:emit("JMP", { target = condb }) end
  self:start(exitb)
end

function Lowering:lower_repeat(stat)
  local bodyb = self:new_block()
  local exitb = self:new_block()
  self:emit("JMP", { target = bodyb })
  self:start(bodyb)
  self.loops[#self.loops + 1] = { breakb = exitb, close_base = #self.close_stack }
  local entry = self:block_entry()
  local prev_entry_count = self.block_entry_count
  self.block_entry_count = entry.local_count
  self:enter_label_scope(entry.local_count)
  self:lower_stats(stat.block.stats, true)
  -- `until` is evaluated in the scope of the body.
  if self.current then
    local cond = self:lower_expr(stat.cond)
    self:emit("JMPIF", { cond = cond, target = exitb })
    self:scrub_temp(cond)
    self:emit("JMP", { target = bodyb })
  end
  self:leave_label_scope()
  self:finish_block_scope(entry)
  self.block_entry_count = prev_entry_count
  self.loops[#self.loops] = nil
  self:start(exitb)
end

function Lowering:lower_numeric_for(stat)
  local base = self:alloc(5)
  self:ensure_slots(base, 5)
  self:lower_into(stat.exprs[1], base)
  self:lower_into(stat.exprs[2], base + 1)
  if stat.exprs[3] then
    self:lower_into(stat.exprs[3], base + 2)
  else
    self:emit("LOADK", { dst = base + 2, k = self:const_int("1", 1) })
  end
  local bodyb = self:new_block()
  local exitb = self:new_block()
  self:emit("FORPREP", { base = base, target = exitb })
  self:start(bodyb)
  local decl = stat.decl
  if decl.captured then
    self:emit("NEWCELL", { dst = decl.slot, src = base + 3 })
  else
    self:emit("MOVE", { dst = decl.slot, src = base + 3 })
  end
  self.loops[#self.loops + 1] = { breakb = exitb, close_base = #self.close_stack }
  self:lower_block(stat.block)
  self.loops[#self.loops] = nil
  self:emit("FORLOOP", { base = base, target = bodyb })
  self:start(exitb)
end

function Lowering:lower_generic_for(stat)
  local nvars = #stat.names
  local it = self:alloc(4)
  self:ensure_slots(it, 4)
  self:lower_explist_fixed(stat.exprs, 4, it)
  -- The fourth value of a generic for is a to-be-closed variable.
  local close_base = #self.close_stack
  self.close_stack[#self.close_stack + 1] = { slot = it + 3, depth = #self.label_scopes }
  self:emit("TBC", { slot = it + 3 })
  local callbase = self:alloc(3 + nvars)
  self:ensure_slots(callbase, 3 + nvars)
  local checkb = self:new_block()
  local bodyb = self:new_block()
  local exitb = self:new_block()
  self:emit("JMP", { target = checkb })
  self:start(bodyb)
  for i, spec in ipairs(stat.decls) do
    local val = callbase + i - 1
    if spec.captured then
      self:emit("NEWCELL", { dst = spec.slot, src = val })
    else
      self:emit("MOVE", { dst = spec.slot, src = val })
    end
  end
  self.loops[#self.loops + 1] = { breakb = exitb, close_base = close_base }
  self:lower_block(stat.block)
  self.loops[#self.loops] = nil
  -- The iterator call belongs to the first control expression's line (the
  -- reference reports a multi-line `for ... in <expr>` at the expression),
  -- not the last line of the loop body.
  self.line = (stat.exprs and stat.exprs[1] and stat.exprs[1].line) or stat.line
  self:emit("JMP", { target = checkb })
  self:start(checkb)
  self:emit("MOVE", { dst = callbase, src = it })
  self:emit("MOVE", { dst = callbase + 1, src = it + 1 })
  self:emit("MOVE", { dst = callbase + 2, src = it + 2 })
  self:emit("CALL", { base = callbase, nargs = 2, nres = nvars + 1 })
  self:emit("JMPIFNOT", { cond = callbase, target = exitb })
  self:emit("MOVE", { dst = it + 2, src = callbase })
  self:emit("JMP", { target = bodyb })
  self:start(exitb)
  -- Lua 5.4 closes the fourth value when the loop ends.
  self:emit("CLOSE", { level = close_base })
  self.close_stack[#self.close_stack] = nil
end

function Lowering:lower_return(stat)
  local exprs = stat.exprs
  local has_close = #self.close_stack > 0
  if #exprs == 0 then
    if has_close then self:emit("CLOSE", { level = 0 }) end
    self:emit("RETURN", { base = 0, n = 0 })
    return
  end
  local base = self:alloc(#exprs)
  self:ensure_slots(base, #exprs)
  local last = exprs[#exprs]
  if #exprs == 1 and last.kind == "Call" and not has_close then
    self:lower_call(last, base, -1, "TAILCALL")
    return
  end
  -- The return expressions are evaluated before <close> variables are
  -- closed (their __close runs after the values exist).
  for i = 1, #exprs - 1 do
    self:lower_into(exprs[i], base + i - 1)
  end
  if is_multi(last) then
    self:lower_multi_at(last, base + #exprs - 1, -1)
    if has_close then self:emit("CLOSE", { level = 0 }) end
    self:emit("RETURN", { base = base, n = -1 })
    self.irfn.needs_top = true
  else
    self:lower_into(last, base + #exprs - 1)
    if has_close then self:emit("CLOSE", { level = 0 }) end
    self:emit("RETURN", { base = base, n = #exprs })
  end
end

function Lowering:lower_break(stat)
  local loop = self.loops[#self.loops]
  if not loop then self:error(stat, "break outside a loop at line " .. tostring(stat.line)) end
  if #self.close_stack > loop.close_base then
    self:emit("CLOSE", { level = loop.close_base })
  end
  self:emit("JMP", { target = loop.breakb })
end

-- goto/label ----------------------------------------------------------

function Lowering:enter_label_scope(entry_count)
  self.label_scopes[#self.label_scopes + 1] =
    { labels = {}, pending = {}, entry_count = entry_count or 0 }
end

function Lowering:leave_label_scope()
  local scope = table.remove(self.label_scopes)
  for name, list in pairs(scope.pending) do
    local parent = self.label_scopes[#self.label_scopes]
    if not parent then
      local g = list[1]
      self:error(g.ast, "no visible label '" .. name .. "' for <goto> at line " .. tostring(g.ast.line))
    end
    for _, g in ipairs(list) do
      -- Leaving a block drops the locals it declared: the reference
      -- updates the pending goto's level the same way (movegotosout).
      if g.count > scope.entry_count then g.count = scope.entry_count end
    end
    parent.pending[name] = parent.pending[name] or {}
    for _, g in ipairs(list) do parent.pending[name][#parent.pending[name] + 1] = g end
  end
end

function Lowering:bind_goto(g, label)
  if label.count > g.count then
    local name = self.local_names[g.count + 1] or "?"
    self:error(g.ast, "goto jumps into the scope of local '" .. name .. "'")
  end
  g.instr.target = label.block
  g.instr.close_to = label.close_count
end

function Lowering:lower_label(stat, is_last)
  local scope = self.label_scopes[#self.label_scopes]
  -- The reference searches every active label of the function, not only
  -- the current block (a label of an enclosing scope is still visible).
  for i = #self.label_scopes, 1, -1 do
    local prev = self.label_scopes[i].labels[stat.name]
    if prev then
      self:error(stat, "label '" .. stat.name .. "' already defined on line " .. tostring(prev.line))
    end
  end
  local block = self:new_block()
  if self.current then self:emit("JMP", { target = block }) end
  self:start(block)
  local count = is_last and self.block_entry_count or self.local_count
  local rec = { block = block, count = count, name = stat.name, line = stat.line,
                close_count = #self.close_stack }
  scope.labels[stat.name] = rec
  local list = scope.pending[stat.name]
  if list then
    for _, g in ipairs(list) do self:bind_goto(g, rec) end
    scope.pending[stat.name] = nil
  end
end

function Lowering:lower_goto(stat)
  local target
  for i = #self.label_scopes, 1, -1 do
    local rec = self.label_scopes[i].labels[stat.name]
    if rec then target = rec; break end
  end
  local instr = self:emit("JMP", { target = target and target.block or nil })
  if target then
    self:bind_goto({ instr = instr, count = self.local_count, ast = stat }, target)
  else
    local scope = self.label_scopes[#self.label_scopes]
    scope.pending[stat.name] = scope.pending[stat.name] or {}
    scope.pending[stat.name][#scope.pending[stat.name] + 1] =
      { instr = instr, count = self.local_count, ast = stat }
  end
end

-- Block bookkeeping ---------------------------------------------------

function Lowering:block_entry()
  return {
    local_count = self.local_count,
    slot_count = #self.local_slots,
    temp_top = self.temp_top,
    close_base = #self.close_stack,
    local_names = #self.local_names,
  }
end

function Lowering:finish_block_scope(entry, top)
  -- Normal-exit closing of <close> variables declared in this block.
  if self.current and #self.close_stack > entry.close_base then
    self:emit("CLOSE", { level = entry.close_base })
  end
  for _ = #self.close_stack, entry.close_base + 1, -1 do
    self.close_stack[#self.close_stack] = nil
  end
  -- Clear the slots of the block's locals on normal exit: the GC scans the
  -- whole static frame, and the reference drops these values when its stack
  -- top moves back.  Without this, weak tables would keep dead locals alive.
  -- The function's outermost block is skipped: its frame is popped next.
  if self.current and not top then
    for i = #self.local_slots, entry.slot_count + 1, -1 do
      local rec = self.local_slots[i]
      if rec.captured then self:emit("SCRUBCELL", { slot = rec.slot }) end
      self:emit("SCRUB", { base = rec.slot, count = 1 })
    end
  end
  for i = #self.local_slots, entry.slot_count + 1, -1 do
    local rec = self.local_slots[i]
    if rec.range then rec.range.end_seq = self.seq end
    self.local_slots[i] = nil
  end
  self.local_count = entry.local_count
  for i = #self.local_names, entry.local_names + 1, -1 do self.local_names[i] = nil end
  self.temp_top = entry.temp_top
end

function Lowering:lower_block(block, top)
  local entry = self:block_entry()
  local prev_entry_count = self.block_entry_count
  self.block_entry_count = entry.local_count
  self:enter_label_scope(entry.local_count)
  self:lower_stats(block.stats)
  self:leave_label_scope()
  -- Normal-exit CLOSE and the implicit RETURN belong to the block's closing
  -- line (the `end`/`elseif`/`until` token), like the reference's bytecode,
  -- so a __close error during function return reports that line.
  do
    local savedline = self.line
    if block.line then self.line = block.line end
    self:finish_block_scope(entry, top)
    if not top then self.line = savedline end
  end
  self.block_entry_count = prev_entry_count
end

function Lowering:lower_stats(stats, tail_visible)
  local n = #stats
  for i, stat in ipairs(stats) do
    -- A label at the end of a block is "last" (its locals are not yet in
    -- scope for it), unless something follows the block that still sees
    -- the block's locals (the `until` of a repeat).
    local is_last = not tail_visible
    for j = i + 1, n do
      if stats[j].kind ~= "Label" then is_last = false; break end
    end
    if stat.kind == "Label" then
      self:lower_label(stat, is_last)
    else
      self:lower_stat_scoped(stat)
    end
  end
end

function Lowering:lower_stat_scoped(stat)
  local mark = self.temp_top
  self.line = stat.line
  self:lower_stat(stat)
  -- Dead temporaries are cleared so the GC (which scans the whole static
  -- frame) does not retain values the reference implementation would drop
  -- when its stack top moves back.  Locals live below temp_base and are
  -- never touched.
  if self.current then
    local from = self.temp_base + mark
    local to = self.temp_base + self.temp_top
    if to > from then
      self:emit("SCRUB", { base = from, count = to - from })
    end
  end
  self.temp_top = mark
end

function Lowering:lower_stat(stat)
  local kind = stat.kind
  if kind == "If" then self:lower_if(stat)
  elseif kind == "Local" then self:lower_local(stat)
  elseif kind == "Return" then self:lower_return(stat)
  elseif kind == "Assign" then self:lower_assign(stat)
  elseif kind == "CallStat" then self:lower_call_stat(stat)
  elseif kind == "LocalFunction" then self:lower_local_function(stat)
  elseif kind == "Do" then self:lower_block(stat.block)
  elseif kind == "FunctionStat" then self:lower_function_stat(stat)
  elseif kind == "While" then self:lower_while(stat)
  elseif kind == "Repeat" then self:lower_repeat(stat)
  elseif kind == "NumericFor" then self:lower_numeric_for(stat)
  elseif kind == "GenericFor" then self:lower_generic_for(stat)
  elseif kind == "Break" then self:lower_break(stat)
  elseif kind == "Goto" then self:lower_goto(stat)
  elseif kind == "Label" then
    self:error(stat, "internal: label must be lowered by lower_block")
  else
    self:error(stat, "cannot lower statement kind '" .. tostring(kind) .. "'")
  end
end

-- Function entry ------------------------------------------------------

function Lowering:lower_function(fninfo)
  self.fninfo = fninfo
  self.irfn = ir.new_function(fninfo.id)
  -- Definition line for debug.getinfo/traceback (source identity is
  -- already carried by the chunk name).
  self.irfn.line = fninfo.ast.kind == "Chunk" and 0 or fninfo.ast.line
  self.irfn.lastline = fninfo.ast.kind == "Chunk" and 0
    or ((fninfo.ast.body and fninfo.ast.body.line) or fninfo.ast.line)
  self.irfn.is_main = fninfo.is_main
  self.irfn.parent = fninfo.parent and fninfo.parent.id or nil
  self.irfn.params = #fninfo.params
  self.irfn.is_vararg = fninfo.is_vararg
  self.irfn.source = self.source
  self.temp_base = fninfo.next_slot
  self.temp_top = 0
  self.max_temp = 0
  self.local_count = 0
  self.local_names = {}
  self.local_slots = {}
  self.close_stack = {}
  self.label_scopes = {}
  self.loops = {}
  self.current = nil
  self.block_entry_count = 0
  self.line = fninfo.ast.line
  self.seq = 0
  self.irfn.local_ranges = {}
  self.const_strs = {}
  self.const_ints = {}
  self.const_nums = {}
  self.const_nil_idx = nil
  self.const_bools = {}

  for _, uv in ipairs(fninfo.upvalues) do
    if uv.from.kind == "local" then
      self.irfn.upvalues[#self.irfn.upvalues + 1] =
        { name = uv.name, from_local = uv.from.decl.slot }
    else
      self.irfn.upvalues[#self.irfn.upvalues + 1] =
        { name = uv.name, from_upvalue = uv.from.index }
    end
  end

  for _, decl in ipairs(fninfo.locals) do
    if decl.captured then self.irfn.has_cells = true end
    self.irfn.slotnames[decl.slot] = decl.name
  end
  for _, p in ipairs(fninfo.params) do
    self.irfn.slotnames[p.slot] = p.name
  end
  if fninfo.env then self.irfn.env_slot = fninfo.env.slot end

  self:start(self:new_block())
  -- Captured parameters: box the incoming argument. NEWCELL reads src
  -- before writing the cell, so dst == src is safe.
  for _, p in ipairs(fninfo.params) do
    if p.captured then self:emit("NEWCELL", { dst = p.slot, src = p.slot }) end
  end
  -- The implicit _ENV of the main chunk is a local like any other; when a
  -- nested function captures it, it must be boxed.  The C prologue has
  -- already stored the globals table in its slot.
  if fninfo.env and fninfo.env.captured then
    self:emit("NEWCELL", { dst = fninfo.env.slot, src = fninfo.env.slot })
  end

  if fninfo.ast.kind == "Chunk" then
    self:lower_block(fninfo.ast.block, true)
  else
    self:lower_block(fninfo.ast.body, true)
  end
  if self.current then
    self:emit("RETURN", { base = 0, n = 0 })
  end
  self.irfn.nslots = fninfo.next_slot + self.max_temp
  if self.irfn.nslots < 1 then self.irfn.nslots = 1 end
  if self.irfn.nslots > ir.MAX_SLOTS then
    self:error(fninfo.ast, "function needs too many registers (" .. self.irfn.nslots .. ")")
  end
  return self.irfn
end

-- Remove empty blocks: an empty block just forwards control to its
-- fallthrough, so every reference to it is redirected there.  Short-circuit
-- lowering can leave such blocks, and the verifier requires non-empty ones.
-- This is normalization, not an optimization: it runs at every -O level.
local function normalize_blocks(fn)
  local changed = true
  while changed do
    changed = false
    local empty
    for _, b in ipairs(fn.blocks) do
      if #b.instrs == 0 and b.next and b.next ~= b then empty = b; break end
    end
    if empty then
      local repl = empty.next
      for _, b in ipairs(fn.blocks) do
        if b.next == empty then b.next = repl end
        for _, ins in ipairs(b.instrs) do
          if ins.target == empty then ins.target = repl end
        end
      end
      for i, b in ipairs(fn.blocks) do
        if b == empty then table.remove(fn.blocks, i); break end
      end
      changed = true
    end
  end
end
M.normalize_blocks = normalize_blocks

function M.lower(resolved, opts)  opts = opts or {}
  local functions = {}
  for _, fninfo in ipairs(resolved.functions) do
    local lw = setmetatable({
      source = opts.source or resolved.chunk.source or "=(source)",
    }, Lowering)
    functions[fninfo.id + 1] = lw:lower_function(fninfo)
    normalize_blocks(functions[fninfo.id + 1])
  end
  return { source = opts.source, functions = functions, root = functions[1] }
end

return M
