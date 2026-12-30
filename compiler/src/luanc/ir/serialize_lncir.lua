-- Serialize the verified top-level/bounded-closure IR subset consumed by the
-- experimental in-process runtime interpreter.
local M = {}
local MAX_NESTING = 8
local MAX_PROGRAM_BYTES = 1024 * 1024

local OP = {
  LOADK=1, MOVE=2, ADD=3, SUB=4, MUL=5, DIV=6, IDIV=7, MOD=8,
  EQ=9, LT=10, LE=11, GETENV=12, SETENV=13, JMP=14,
  JMPIF=15, JMPIFNOT=16, SCRUB=17, RETURN=18, UNM=19,
  NEWTABLE=20, GETTABLE=21, SETTABLE=22, GETFIELD=23, SETFIELD=24, CALL=25,
  RETURNVARARGS=26, VARARGFIXED=27, GETUPVAL=28, SETUPVAL=29,
  NEWCELL=30, GETCELL=31, SETCELL=32, CLOSE=33, CLOSURE=34,
  CALLRETURN=35, ARGFIXED=36, CALLTAIL=37, CALLTAILRETURN=38,
  SETLIST=39, SETLISTCALL=40, SETLISTVARARGS=41, CALLTAILVARARGS=42,
  CALLVARARGS=43, CALLTAILVARARGSCALL=44, CALLTAILVARARGSCALLRETURN=45,
  CALLTOP=46, SETLISTTOP=47, RETURN_TOP=48, TBC=49, NOT=50, CONCAT=51, TAILCALL=52,
  LEN=53, FORPREP=54, FORLOOP=55, SCRUBCELL=56,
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
  if type(lowered) ~= "table" or type(lowered.functions) ~= "table" or #lowered.functions == 0 then
    fail("no function to serialize")
  end
  local byid = {}
  for _, fn in ipairs(lowered.functions) do byid[fn.id] = fn end
  local root = lowered.functions[1]
  if root.parent ~= nil then fail("interpreter root cannot be nested") end
  -- Validate ancestry iteratively before recursive serialization, so malformed
  -- parent cycles cannot consume the host Lua stack.
  local depths = {[root.id] = 0}
  for _, fn in ipairs(lowered.functions) do
    if fn ~= root then
      local path, seen, cur = {}, {}, fn
      while cur ~= root do
        if not cur or seen[cur.id] then fail("invalid nested closure ancestry") end
        seen[cur.id] = true
        path[#path + 1] = cur
        cur = byid[cur.parent]
      end
      local depth = #path
      if depth > MAX_NESTING then fail("nested closure depth exceeds supported limit") end
      for i = #path, 1, -1 do depths[path[i].id] = #path - i + 1 end
    end
  end

  local package_bytes = 0
  local function serialize_fn(fn, depth)
  if depth > MAX_NESTING then fail("nested closure depth exceeds supported limit") end
  local roff = depth == 0 and 0 or 1
  local closure_consts, consts = {}, {}
  for i, c in ipairs(fn.consts) do consts[i] = c end
  if depth == 0 and #fn.upvalues > 0 and not
      (#fn.upvalues == 1 and fn.upvalues[1].name == "_ENV" and fn.upvalues[1].from_upvalue == 1) then
    fail("root function upvalues are unsupported")
  end
  local nregs = u16(fn.nslots + roff, "register count")
  if nregs < 2 or nregs > 4096 then fail("register count is outside supported bounds for F" .. tostring(fn.id)) end
  if depth == 0 then parent_nregs = nregs end
  if #consts > 4096 then fail("too many constants") end

  for _, block in ipairs(fn.blocks) do
    for _, i in ipairs(block.instrs) do
      if i.op == "CLOSURE" then
        local child = byid[i.fid]
        if not child or child.parent ~= fn.id or depths[child.id] ~= depth + 1 then
          fail("closure target is not a validated child function")
        end
        if #child.upvalues > 255 then fail("nested closure has too many captures") end
        local child_code = serialize_fn(child, depth + 1)
        local desc = {}
        for _, uv in ipairs(child.upvalues) do
          if uv.from_local ~= nil then
            local slot = uv.from_local + roff
            if slot >= nregs then fail("nested closure local capture is outside parent registers") end
            desc[#desc + 1] = string.char(1) .. string.pack("<I2", u16(slot, "capture slot"))
          elseif uv.from_upvalue ~= nil and depth > 0 then
            local index = uv.from_upvalue - 1
            if index < 0 or index >= #fn.upvalues then fail("nested closure upvalue capture is outside parent captures") end
            desc[#desc + 1] = string.char(2) .. string.pack("<I2", u16(index, "capture upvalue"))
          else
            fail("nested closure capture source is unsupported")
          end
        end
        local payload = string.pack("<I4I2", #child_code, #child.upvalues) ..
          table.concat(desc) .. child_code
        package_bytes = package_bytes + #payload
        if package_bytes > MAX_PROGRAM_BYTES or #payload > MAX_PROGRAM_BYTES then
          fail("nested closure package exceeds size limit")
        end
        consts[#consts + 1] = { kind = "closure", value = payload }
        closure_consts[i] = #consts - 1
        if #consts > 4096 then fail("too many constants") end
      end
    end
  end

  local ins, pc_by_block, return_varargs, open_varargs = {}, {}, {}, {}
  local prelude_n = fn.params > 0 and 1 or 0
  if fn.params < 0 or fn.params > 65535 or fn.params + roff > nregs then
    fail("fixed parameter window is outside supported bounds")
  end
  local return_calls, open_call_returns, open_arg_calls, open_arg_tailreturns, open_arg_vararg_tailreturns, open_arg_vararg_calls, open_list_calls, open_list_varargs, consumed_calls, open_arg_composed_varargs = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
  local top_producers, top_inputs, top_lists, top_returns = {}, {}, {}, {}
  -- Keep the adjacency/layout metadata in registers, but keep the actual
  -- runtime-sized result tuple on the VM stack. This permits more than the
  -- register-file's former 16-value scratch window without overwriting live
  -- IR registers.
  for _, block in ipairs(fn.blocks) do
    for at, producer in ipairs(block.instrs) do
      if producer.op == "CALL" and producer.nres == -1 and
         not (at > 1 and block.instrs[at - 1].op == "VARARG" and block.instrs[at - 1].n == -1) then
        local consumer = block.instrs[at + 1]
        if consumer and (consumer.op == "CALL" or consumer.op == "TAILCALL") and
           consumer.nargs == -1 and consumer.base < producer.base and
           producer.base - consumer.base >= 1 and producer.base - consumer.base <= 16 then
          top_producers[producer] = true
          top_inputs[consumer] = { prefix = producer.base - consumer.base - 1, producer = producer }
        elseif consumer and consumer.op == "SETLIST" and consumer.count == -1 and
               producer.base >= consumer.base and producer.base - consumer.base <= 49 then
          top_producers[producer] = true
          top_lists[consumer] = { producer = producer, prefix = producer.base - consumer.base }
        elseif consumer and consumer.op == "RETURN" and consumer.n == -1 and
               producer.base >= consumer.base and producer.base - consumer.base <= 15 then
          top_producers[producer] = true
          top_returns[consumer] = { producer = producer, prefix = producer.base - consumer.base }
        end
      end
    end
  end
  -- Fixed-count vararg reads have statically bounded register windows and
  -- start after fn.params. Open results are supported as direct final returns,
  -- as the final argument suffix of a fixed-result call, and in the same suffix
  -- when the outer call is returned. The recognized TAILCALL encodings below
  -- do not implement frame-replacing tail calls.
  -- Fold the adjacent VARARG(-1)/RETURN(-1) pair into one runtime opcode so
  -- the interpreter can copy the incoming argument window without inventing
  -- general dynamic-top/register semantics.
  for _, block in ipairs(fn.blocks) do
    if pc_by_block[block.id] ~= nil then fail("duplicate block id") end
    for at, i in ipairs(block.instrs) do
      if i.op == "VARARG" then
        if i.n == -1 then
          local ret = block.instrs[at + 1]
          if fn.params > 1023 then
            fail("open vararg parameter offset exceeds supported bounds")
          elseif ret and ret.op == "SETLIST" and ret.count == -1 and
             i.dst >= ret.base and i.dst - ret.base <= 49 then
            open_list_varargs[ret] = { vararg = i, prefix = i.dst - ret.base }
            open_varargs[i] = true
          elseif ret and ret.op == "RETURN" and ret.n == -1 and ret.base <= i.dst then
            return_varargs[ret] = i
            open_varargs[i] = true
          elseif ret and ret.op == "TAILCALL" and ret.nargs == -1 and
                 i.dst > ret.base and i.dst - ret.base - 1 <= 15 then
            open_arg_vararg_tailreturns[ret] = { vararg = i, prefix = i.dst - ret.base - 1 }
            open_varargs[i] = true
          elseif ret and ret.op == "CALL" and ret.nargs == -1 and
                 (ret.nres == -1 or ret.nres == 1) and
                 block.instrs[at + 2] and
                 ((block.instrs[at + 2].op == "CALL" and
                   block.instrs[at + 2].nres >= 0 and block.instrs[at + 2].nres <= 8) or
                  block.instrs[at + 2].op == "TAILCALL") and
                 ((ret.nres == -1 and block.instrs[at + 2].nargs == -1) or
                  (ret.nres == 1 and
                   block.instrs[at + 2].nargs == ret.base - block.instrs[at + 2].base)) and
                 ret.base > block.instrs[at + 2].base and
                 ret.base - block.instrs[at + 2].base - 1 <= 15 and
                 i.dst > ret.base and i.dst - ret.base - 1 <= 15 then
            local outer = block.instrs[at + 2]
            open_arg_composed_varargs[outer] = {
              inner = ret, vararg = i,
              prefix = ret.base - outer.base - 1,
              inner_prefix = i.dst - ret.base - 1,
              inner_one = ret.nres == 1,
            }
            open_varargs[i] = true
            consumed_calls[ret] = true
          elseif ret and ret.op == "CALL" and ret.nargs == -1 and
                 ret.nres >= 0 and ret.nres <= 8 and
                 i.dst > ret.base and i.dst - ret.base - 1 <= 15 then
            open_arg_vararg_calls[ret] = { vararg = i, prefix = i.dst - ret.base - 1 }
            open_varargs[i] = true
          else
            fail("open varargs are supported only in a final return, table-list, or bounded call-argument suffix")
          end
        elseif type(i.n) ~= "number" or i.n < 0 or i.n ~= math.floor(i.n) or i.n > 65535 then
          fail("fixed vararg result count is invalid")
        end
      elseif i.op == "CALL" and i.nres == -1 and not top_producers[i] and not top_inputs[i] then
        local ret = block.instrs[at + 1]
        if ret and ret.op == "SETLIST" and ret.count == -1 and
           i.base >= ret.base and i.base - ret.base <= 49 and
           i.nargs >= 0 and i.nargs <= 16 then
          open_list_calls[ret] = { inner = i, prefix = i.base - ret.base }
          consumed_calls[i] = true
        elseif ret and ret.op == "CALL" and open_arg_composed_varargs[ret] then
          consumed_calls[i] = true
        elseif ret and ret.op == "CALL" and ret.nargs == -1 and ret.nres >= 0 and ret.nres <= 8 and
           i.nargs >= 0 and i.nargs <= 16 and ret.base < i.base and
           i.base - ret.base >= 1 and i.base - ret.base <= 16 then
          local prefix = i.base - ret.base - 1
          open_arg_calls[ret] = { inner = i, prefix = prefix }
          consumed_calls[i] = true
        elseif ret and ret.op == "TAILCALL" and ret.nargs == -1 and
               i.nargs >= 0 and i.nargs <= 16 and ret.base < i.base and
               i.base - ret.base >= 1 and i.base - ret.base <= 16 then
          local prefix = i.base - ret.base - 1
          open_arg_tailreturns[ret] = { inner = i, prefix = prefix }
          consumed_calls[i] = true
        end
        if not consumed_calls[i] and (not ret or ret.op ~= "RETURN" or ret.n ~= -1 or ret.base > i.base) then
          fail("open call results are supported only in the final return or final call argument")
        end
        if not consumed_calls[i] and ret and ret.op == "RETURN" then
          if i.base - ret.base > 65535 then fail("open call prefix is outside supported bounds") end
          return_calls[ret] = i
          open_call_returns[i] = ret
        end
      elseif i.op == "CALL" and i.nres == 1 then
        local ret = block.instrs[at + 1]
        if ret and not open_arg_composed_varargs[ret] and ret.op == "TAILCALL" and
           ret.nargs >= 0 and ret.nargs <= 16 and
           ret.base < i.base and i.base - ret.base >= 1 and i.base - ret.base <= 16 and
           ret.nargs == i.base - ret.base then
          open_arg_tailreturns[ret] = { inner = i, prefix = ret.nargs - 1, one = true }
          consumed_calls[i] = true
        end
      elseif i.op == "RETURN" and i.n == -1 and not return_varargs[i] and not top_returns[i] then
        local prev = block.instrs[at - 1]
        if return_calls[i] then
          -- A fixed-arity call immediately before this return supplies the
          -- open suffix. CALLRETURN encodes the fixed prefix and call window.
        elseif not prev or prev.op ~= "VARARG" or prev.n ~= -1 or prev.dst < i.base then
          fail("variable-result return must forward the final varargs directly")
        else
          return_varargs[i] = prev
        end
      end
    end
  end
  for block_index, block in ipairs(fn.blocks) do
    pc_by_block[block.id] = #ins
    local last_emitted
    for _, i in ipairs(block.instrs) do
      if not open_varargs[i] and not return_calls[i] and not consumed_calls[i] then
        ins[#ins + 1] = { ir = i, block = block }
        last_emitted = i
      end
    end
    local last_op = last_emitted and last_emitted.op
    local has_explicit_edge = last_op == "JMP" or last_op == "JMPIF" or
      last_op == "JMPIFNOT" or last_op == "RETURN" or last_op == "TAILCALL"
    if block.next and block.next ~= fn.blocks[block_index + 1] and not has_explicit_edge then
      ins[#ins + 1] = {
        ir = { op = "JMP", target = block.next, line = last_emitted and last_emitted.line },
        block = block,
      }
    end
  end
  if #ins == 0 or #ins > 65535 then fail("instruction count is outside supported bounds") end
  if #ins + prelude_n > 65535 then fail("instruction count is outside supported bounds") end

  -- lnc_call reserves two words beyond function+arguments for the normal
  -- call window. Reserve that space in the serialized register window too.
  for _, rec in ipairs(ins) do
    local i = rec.ir
    if i.op == "CALL" and not consumed_calls[i] then
      local base = u16(i.base, "call base")
      local openva = open_arg_vararg_calls[i]
      local composed = open_arg_composed_varargs[i]
      local topin = top_inputs[i]
      local nargs = (topin and (topin.prefix + 1)) or
        (open_arg_calls[i] and (open_arg_calls[i].prefix + 1)) or
        (openva and (openva.prefix + 1)) or (composed and (composed.prefix + 1)) or
        u16(i.nargs, "call argument count")
      local callbase = base + roff
      if callbase == 0 or nargs > 16 then fail("call arity is outside supported bounds") end
      if composed then
        local innerbase = u16(composed.inner.base, "composed inner call base") + roff
        local nres = u16(i.nres, "call result count")
        if composed.prefix > 15 or composed.inner_prefix > 15 or fn.params > 1023 or
           innerbase ~= callbase + composed.prefix + 1 or
           composed.vararg.dst + roff ~= innerbase + composed.inner_prefix + 1 or
             composed.inner.nargs ~= -1 or
             (composed.inner_one and i.nargs ~= composed.prefix + 1) or
             (not composed.inner_one and i.nargs ~= -1) or
           innerbase + composed.inner_prefix + 2 > 4096 or callbase + nres > 4096 then
          fail("composed open-vararg call is outside the bounded register window")
        end
        nregs = math.max(nregs, innerbase + composed.inner_prefix + 2, callbase + nres)
      elseif openva then
        if openva.prefix > 15 or fn.params > 1023 or i.nargs ~= -1 or
           openva.vararg.dst + roff ~= callbase + openva.prefix + 1 then
          fail("open vararg call is outside the bounded argument window")
        end
        local nres = u16(i.nres, "call result count")
        if callbase + nargs + 2 > 4096 or callbase + nres > 4096 then
          fail("open vararg call register window is outside supported bounds")
        end
        nregs = math.max(nregs, callbase + nargs + 2, callbase + nres)
      elseif open_arg_calls[i] then
        local rec = open_arg_calls[i]
        local innerbase = rec.inner.base + roff
        if callbase + rec.prefix + 1 ~= innerbase or rec.inner.nargs < 0 then
          fail("open final call argument is not in a bounded adjacent register window")
        end
        nregs = math.max(nregs, innerbase + rec.inner.nargs + 2)
      elseif top_inputs[i] or top_producers[i] then
        local input = top_inputs[i]
        local prefix = input and input.prefix or 0
        if input and (prefix > 15 or input.producer.base ~= i.base + prefix + 1) then
          fail("open-result call input is outside the adjacent top window")
        end
        if i.nres == -1 and not top_producers[i] then
          fail("open-result call output has no bounded consumer")
        end
        if i.nres ~= -1 and (i.nres < 0 or i.nres > 8) then
          fail("open-result call fixed result count is outside supported bounds")
        end
        local input_window = i.base + roff + prefix + 1
        local fixed_input_window = not input and i.nargs >= 0 and
          (i.base + roff + i.nargs + 1) or 0
        nregs = math.max(nregs, input_window, fixed_input_window,
          i.base + roff + math.max(0, i.nres))
      elseif i.nres == -1 then
        if not open_call_returns[i] then fail("open-result calls are supported only in the final return position") end
        if callbase + nargs + 2 > 4096 then fail("call register window is outside supported bounds") end
        nregs = math.max(nregs, callbase + nargs + 2)
      else
        local nres = u16(i.nres, "call result count")
        if nres > 8 then fail("call arity is outside supported bounds") end
        if callbase + nargs + 2 > 4096 or callbase + nres > 4096 then fail("call register window is outside supported bounds") end
        nregs = math.max(nregs, callbase + nargs + 2, callbase + nres)
      end
    elseif i.op == "TAILCALL" and top_inputs[i] then
      local input = top_inputs[i]
      if input.prefix > 15 or input.producer.base ~= i.base + input.prefix + 1 or
         i.base + input.prefix + 2 > 4096 then
        fail("open-result tail-call input is outside the bounded top window")
      end
      nregs = math.max(nregs, i.base + input.prefix + 2)
    elseif i.op == "TAILCALL" and open_arg_composed_varargs[i] then
      local rec = open_arg_composed_varargs[i]
      local callbase = u16(i.base, "composed open-return call base") + roff
      local innerbase = rec.inner.base + roff
      if callbase == 0 or rec.prefix > 15 or rec.inner_prefix > 15 or fn.params > 1023 or
         callbase + rec.prefix + 1 ~= innerbase or
         rec.vararg.dst + roff ~= innerbase + rec.inner_prefix + 1 or
         rec.inner.nargs ~= -1 or
         (rec.inner_one and i.nargs ~= rec.prefix + 1) or
         (not rec.inner_one and i.nargs ~= -1) or
         innerbase + rec.inner_prefix + 2 > 4096 then
        fail("composed open-vararg return is outside the bounded call window")
      end
      nregs = math.max(nregs, innerbase + rec.inner_prefix + 2)
    elseif i.op == "TAILCALL" and open_arg_vararg_tailreturns[i] then
      local rec = open_arg_vararg_tailreturns[i]
      local callbase = u16(i.base, "tail-return call base") + roff
      if callbase == 0 or rec.prefix > 15 or callbase + rec.prefix + 2 > 4096 or
         rec.vararg.dst + roff ~= callbase + rec.prefix + 1 or i.nargs ~= -1 then
        fail("open vararg tail-return is outside the bounded call window")
      end
      nregs = math.max(nregs, callbase + rec.prefix + 2)
    elseif i.op == "TAILCALL" and open_arg_tailreturns[i] then
      local rec = open_arg_tailreturns[i]
      local callbase = u16(i.base, "tail-return call base") + roff
      local innerbase = rec.inner.base + roff
      if callbase == 0 or callbase + rec.prefix + 2 > 4096 or
         callbase + rec.prefix + 1 ~= innerbase or rec.inner.nargs < 0 or
         (rec.one and i.nargs ~= rec.prefix + 1) or (not rec.one and i.nargs ~= -1) then
        fail("open final tail-return argument is outside the bounded call window")
      end
      nregs = math.max(nregs, innerbase + rec.inner.nargs + 2)
    elseif i.op == "SETLIST" then
      local opentop = top_lists[i]
      local openlist = open_list_calls[i]
      local openva = open_list_varargs[i]
      local table_r = u16(i.table, "table list register") + roff
      local start = u16(i.start, "table list start")
      if table_r == 0 or table_r >= 4096 then fail("table list register is outside supported bounds") end
      if opentop then
        local producer = opentop.producer
        if opentop.prefix > 49 or producer.base ~= i.base + opentop.prefix or
           producer.nres ~= -1 or i.start < 1 or i.start + opentop.prefix > 65536 then
          fail("open table-list top window is outside supported bounds")
        end
        nregs = math.max(nregs, producer.base + roff + 1)
      elseif openlist then
        local callbase = u16(openlist.inner.base, "table list call base") + roff
        local nargs = u16(openlist.inner.nargs, "table list call argument count")
        local base = u16(i.base, "table list base") + roff
        if openlist.prefix > 49 or callbase == 0 or
           callbase < openlist.prefix or callbase - openlist.prefix ~= base or
           callbase + nargs + 2 > 4096 then
          fail("open table-list call is outside the bounded register window")
        end
        nregs = math.max(nregs, callbase + nargs + 2)
      elseif openva then
        local varargbase = u16(openva.vararg.dst, "table list vararg base") + roff
        local base = u16(i.base, "table list base") + roff
        if openva.prefix > 49 or varargbase < openva.prefix or
           varargbase - openva.prefix ~= base or start + openva.prefix > 65536 then
          fail("open vararg table-list suffix is outside the bounded list window")
        end
        nregs = math.max(nregs, varargbase + 1)
      elseif i.count < 0 then
        fail("open SETLIST supports only a final bounded call suffix")
      elseif i.count > 65535 or start + i.count > 65536 then
        fail("fixed table-list window is outside supported bounds")
      else
        local base = u16(i.base, "table list base") + roff
        nregs = math.max(nregs, base + i.count)
      end
    elseif i.op == "RETURN" and top_returns[i] then
      local producer = top_returns[i].producer
      if top_returns[i].prefix > 15 or producer.base ~= i.base + top_returns[i].prefix or
         producer.nres ~= -1 then
        fail("open return top window is outside supported bounds")
      end
      nregs = math.max(nregs, producer.base + roff + 1)
    end
  end
  if nregs > 4096 then fail("register count is outside supported bounds") end

  local chunks = { "LNCIR1\0\0", string.pack("<I2I2I4", nregs, #consts, #ins + prelude_n) }
  for _, c in ipairs(consts) do
    if c.kind == "nil" then chunks[#chunks + 1] = "\0"
    elseif c.kind == "bool" then chunks[#chunks + 1] = "\1" .. string.char(c.value and 1 or 0)
    elseif c.kind == "int" then chunks[#chunks + 1] = "\2" .. pack_i64(c.text)
    elseif c.kind == "num" then chunks[#chunks + 1] = "\3" .. string.pack("<d", c.value)
    elseif c.kind == "str" then
      if #c.value > 65535 then fail("string constant is too long") end
      chunks[#chunks + 1] = "\4" .. string.pack("<I2", #c.value) .. c.value
    elseif c.kind == "closure" then
      chunks[#chunks + 1] = "\5" .. string.pack("<I4", #c.value) .. c.value
    else fail("unsupported constant kind " .. tostring(c.kind)) end
  end
  local first_ins = #table.concat(chunks)

  if prelude_n == 1 then
    chunks[#chunks + 1] = string.char(OP.ARGFIXED) .. string.pack("<I2I2I2I2",
      1, 0, 0, u16(fn.params, "fixed parameter count"))
  end

  for pc, rec in ipairs(ins) do
    local i, block = rec.ir, rec.block
    local op, x, y, z, imm = i.op, 0, 0, 0, 0
    if op == "LOADK" then x, imm = i.dst + roff, i.k - 1
    elseif op == "MOVE" then x, y = i.dst + roff, i.src + roff
    elseif op == "ADD" or op == "SUB" or op == "MUL" or op == "DIV" or
           op == "IDIV" or op == "MOD" or op == "EQ" or op == "LT" or op == "LE" then
      x, y, z = i.dst + roff, i.a + roff, i.b + roff
    elseif op == "UNM" then x, y = i.dst + roff, (i.src or i.a) + roff
    elseif op == "LEN" then x, y = i.dst + roff, i.a + roff
    elseif op == "NOT" then x, y = i.dst + roff, i.a + roff
    elseif op == "CONCAT" then x, y, z = i.dst + roff, i.a + roff, i.b + roff
    elseif op == "FORPREP" or op == "FORLOOP" then
      x, imm = i.base + roff, pc_by_block[i.target.id] + prelude_n
    elseif op == "SCRUBCELL" then x = i.slot + roff
    elseif op == "GETFIELD" and depth == 0 and i.obj == 0 then x, imm, op = i.dst + roff, i.k - 1, "GETENV"
    elseif op == "SETFIELD" and depth == 0 and i.obj == 0 then x, imm, op = i.src + roff, i.k - 1, "SETENV"
    elseif op == "NEWTABLE" then x = i.dst + roff
    elseif op == "GETTABLE" then x, y, z = i.dst + roff, i.obj + roff, i.key + roff
    elseif op == "SETTABLE" then x, y, z = i.table + roff, i.key + roff, i.value + roff
    elseif op == "GETFIELD" then x, y, imm = i.dst + roff, i.obj + roff, i.k - 1
    elseif op == "SETFIELD" then x, y, imm = i.obj + roff, i.src + roff, i.k - 1
    elseif op == "CALL" then
      local ret = open_call_returns[i]
      local openarg = open_arg_calls[i]
      local openva = open_arg_vararg_calls[i]
      local composed = open_arg_composed_varargs[i]
      if top_inputs[i] or top_producers[i] then
        local input = top_inputs[i]
        x, y, z = i.base + roff, input and input.prefix or i.nargs, input and 1 or 0
        if i.nres == -1 then imm = 0xffff else imm = i.nres end
        op = "CALLTOP"
      elseif composed then
        x, y, z, imm, op = i.base + roff, composed.prefix,
          fn.params * 16 + composed.inner_prefix,
          i.nres + (composed.inner_one and 0x8000 or 0), "CALLTAILVARARGSCALL"
      elseif openva then
        x, y, z, imm, op = i.base + roff, openva.prefix, fn.params, i.nres, "CALLVARARGS"
      elseif openarg then
        x, y, z, imm, op = i.base + roff, openarg.prefix, openarg.inner.nargs, i.nres, "CALLTAIL"
      elseif ret then
        if i.nargs < 0 or i.nargs > 16 then fail("open-result call argument count is outside supported bounds") end
        x, y, z, imm, op = ret.base + roff, i.base - ret.base, i.nargs, 0, "CALLRETURN"
      else
        x, y, z = i.base + roff, i.nargs, i.nres
        if y < 0 or z < 0 then fail("variable-arity calls are unsupported") end
      end
    elseif op == "TAILCALL" then
      local composed = open_arg_composed_varargs[i]
      local openva = open_arg_vararg_tailreturns[i]
      if top_inputs[i] then
        x, y, z, imm, op = i.base + roff, top_inputs[i].prefix, 1, 0xfffe, "CALLTOP"
      elseif composed then
        x, y, z, imm, op = i.base + roff, composed.prefix,
          fn.params * 16 + composed.inner_prefix,
          composed.inner_one and 0x8000 or 0, "CALLTAILVARARGSCALLRETURN"
      elseif openva then
        x, y, z, imm, op = i.base + roff, openva.prefix, fn.params, 0, "CALLTAILVARARGS"
      else
        local openarg = open_arg_tailreturns[i]
        if openarg then
          x, y, z, imm, op = i.base + roff, openarg.prefix, openarg.inner.nargs,
            openarg.one and 1 or 0, "CALLTAILRETURN"
        elseif i.nargs >= 0 and i.nargs <= 16 then
          x, y, z, imm, op = i.base + roff, i.nargs, 0, 0, "TAILCALL"
        else
          fail("open-argument TAILCALL is unsupported")
        end
      end
    elseif op == "SETLIST" then
      local opentop = top_lists[i]
      local openlist = open_list_calls[i]
      local openva = open_list_varargs[i]
      if opentop then
        x, y, z, imm, op = i.table + roff, i.base + roff, opentop.prefix, i.start, "SETLISTTOP"
      elseif openlist then
        x, y = i.table + roff, openlist.inner.base + roff
        z, imm, op = openlist.prefix + openlist.inner.nargs * 256, i.start, "SETLISTCALL"
      elseif openva then
        x, y, z, imm, op = i.table + roff, openva.vararg.dst + roff,
          openva.prefix + fn.params * 64, i.start, "SETLISTVARARGS"
      elseif i.count >= 0 then
        x, y, z, imm = i.table + roff, i.base + roff, i.count, i.start
      else
        fail("open SETLIST supports only a final bounded call suffix")
      end
    elseif op == "GETUPVAL" then x, y = i.dst + roff, i.index - 1
    elseif op == "SETUPVAL" then x, y = i.index - 1, i.src + roff
    elseif op == "NEWCELL" then
      x, y, z = i.dst + roff, i.src and (i.src + roff) or 0, i.src ~= nil and 1 or 0
    elseif op == "GETCELL" then x, y = i.dst + roff, i.cell + roff
    elseif op == "SETCELL" then x, y = i.cell + roff, i.src + roff
    elseif op == "TBC" then
      x, y, op = i.slot + roff, i.iscell and 1 or 0, "TBC"
    elseif op == "CLOSE" then
      -- `level` counts live to-be-closed entries in this frame; the child
      -- register offset applies to TBC slots, not to this relative count.
      x, op = i.level, "CLOSE"
    elseif op == "CLOSURE" then
      local ci = closure_consts[i]
      if ci == nil then fail("closure has no validated package") end
      x, imm = i.dst + roff, ci
    elseif op == "VARARG" then
      if i.n < 0 then fail("unsupported open vararg instruction") end
      x, y, imm, op = i.dst + roff, fn.params, i.n, "VARARGFIXED"
    elseif op == "JMP" then imm = pc_by_block[i.target.id] + prelude_n
    elseif op == "JMPIF" or op == "JMPIFNOT" then
      x = i.cond + roff
      local nextrec = ins[pc + 1]
      if nextrec and nextrec.block == block then
        z = pc + prelude_n
      else
        z = block.next and pc_by_block[block.next.id] + prelude_n
      end
      imm = pc_by_block[i.target.id] + prelude_n
      if z == nil then fail("conditional branch has no fallthrough block") end
    elseif op == "SCRUB" then x, imm = i.base + roff, i.count
    elseif op == "RETURN" then
      x = i.base + roff
      if i.n == -1 then
        local top = top_returns[i]
        local va = return_varargs[i]
        if top then
          x, y, z, imm, op = i.base + roff, top.prefix, top.producer.base + roff, 0, "RETURN_TOP"
        elseif va then
          if va.dst < i.base then fail("invalid open vararg return") end
          y, z, op = va.dst - i.base, fn.params, "RETURNVARARGS"
        elseif not return_calls[i] then
          fail("invalid open variable-result return")
        end
      else imm = i.n end
    else fail("unsupported opcode " .. tostring(op)) end
    local opcode = OP[op]
    if not opcode then fail("unsupported opcode " .. tostring(op)) end
    if type(imm) ~= "number" then fail("branch target is outside the function") end
    chunks[#chunks + 1] = string.char(opcode) .. string.pack("<I2I2I2I2",
      u16(x, "x operand"), u16(y, "y operand"), u16(z, "z operand"), u16(imm, "immediate"))
  end
  local result = table.concat(chunks)
  if depth == 0 and #result > MAX_PROGRAM_BYTES then fail("program exceeds size limit") end
  return result, first_ins
  end
  return serialize_fn(root, 0)
end

return M
