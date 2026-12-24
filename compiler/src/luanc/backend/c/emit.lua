-- C backend for LuaNC.
--
-- Lowers each verified IR function to a C function with direct control
-- flow (labels/gotos mirror the CFG), real C arithmetic calls into the
-- runtime, and no opcode dispatch loop.  The generated translation unit
-- includes luanc_rt.h and is linked against luanc_rt.c + luanc_lib.c.

local ir = require("luanc.ir.ir")
local types = require("luanc.analysis.types")

local M = {}
-- Version of the Native Dynamic ABI (entry points, value layout and state
-- fields a loaded module may use).  Bump it on any incompatible change.
M.DYNABI = "luanc-dynamic-6"

-- Content signature of the runtime sources this compiler emits against.
-- Every dynamic module exports it (lnc_dynruntime) and the host checks it
-- before using the module: a host and a module from different runtimes are
-- never mixed.
local runtime_sig
function M.runtime_signature()
  if not runtime_sig then
    local signature = require("luanc.backend.c.signature")
    runtime_sig = signature.runtime(M.runtime_dir, signature.SOURCES)
  end
  return runtime_sig
end

-- Location of the C runtime sources that generated executables link
-- against.  Resolved without the `debug` library so a self-hosted
-- (compiled) compiler works: LUANC_RUNTIME_DIR overrides, then layouts
-- relative to the executable - a repository checkout (tools/, tests/ and
-- benchmarks/ sit one level below src/) or an installed prefix
-- (bin/luanc with share/luanc/runtime) - and finally the current
-- directory's src/.  The first candidate that actually contains the
-- header wins, so an installation is relocatable.
local function executable_path(name)
  if name:find("/", 1, true) or name:find("\\", 1, true) then return name end
  for dir in (os.getenv("PATH") or ""):gmatch("[^:]+") do
    local cand = dir .. "/" .. name
    local f = io.open(cand, "rb")
    if f then f:close(); return cand end
  end
  return name
end

local function find_runtime_dir()
  local env = os.getenv("LUANC_RUNTIME_DIR")
  if env and env ~= "" then return env end
  local candidates = {}
  local self = arg and arg[0]
  if self then
    -- The executable may sit several levels below the tree that owns the
    -- sources (a checkout's build/native/luanc, an installed prefix's
    -- bin/luanc), so every layout is tried at the executable's directory
    -- and at each of its parents:
    --   checkout: <root>/src/luanc/backend/c/runtime
    --             (TermLib keeps the compiler under <root>/compiler/src)
    --   prefix:   <prefix>/share/luanc/runtime
    local base = executable_path(self):match("^(.*)[/\\][^/\\]*$") or "."
    for _ = 1, 6 do
      candidates[#candidates + 1] = base .. "/src/luanc/backend/c/runtime"
      candidates[#candidates + 1] = base .. "/compiler/src/luanc/backend/c/runtime"
      candidates[#candidates + 1] = base .. "/share/luanc/runtime"
      local parent = base:match("^(.*)[/\\][^/\\]*$")
      if not parent or parent == base or parent == "" then break end
      base = parent
    end
  end
  candidates[#candidates + 1] = "src/luanc/backend/c/runtime"
  candidates[#candidates + 1] = "compiler/src/luanc/backend/c/runtime"
  for _, cand in ipairs(candidates) do
    local f = io.open(cand .. "/luanc_rt.h", "rb")
    if f then f:close(); return cand end
  end
  return candidates[1] or "src/luanc/backend/c/runtime"
end
M.runtime_dir = find_runtime_dir()

-- C string literal for arbitrary bytes.  Octal escapes are used for
-- anything non-printable: they are exact (three digits) and avoid the
-- greedy \x problem and trigraphs.
local function cstring(bytes)
  local out = { '"' }
  for i = 1, #bytes do
    local b = bytes:byte(i)
    if b == 34 then out[#out + 1] = '\\"'
    elseif b == 92 then out[#out + 1] = "\\\\"
    elseif b == 10 then out[#out + 1] = "\\n"
    elseif b == 13 then out[#out + 1] = "\\r"
    elseif b == 9 then out[#out + 1] = "\\t"
    elseif b >= 32 and b < 127 and b ~= 63 then out[#out + 1] = string.char(b)
    else out[#out + 1] = string.format("\\%03o", b) end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

local function c_int(text)
  if text:match("^0[xX]") then
    local digits = text:sub(3):gsub("[^%x]", "")
    if #digits > 16 then digits = digits:sub(-16) end
    digits = digits:gsub("^0+", "")
    if digits == "" then digits = "0" end
    return "(int64_t)UINT64_C(0x" .. digits:upper() .. ")"
  end
  local digits = text:gsub("^0+", "")
  if digits == "" then digits = "0" end
  return "INT64_C(" .. digits .. ")"
end

local function c_num(entry)
  local t = entry.text
  local v = entry.value
  if v == math.huge then return "(double)INFINITY" end
  if v ~= v then return "(double)NAN" end
  if v == 0 then return "0.0" end
  if t:match("^%.") then t = "0" .. t end
  if t:match("%.$") then t = t .. "0" end
  if t:match("^0[xX]") then
    if not t:find("[pP]") then t = t .. "p0" end
  elseif not t:find("[%.eE]") then
    t = t .. ".0"
  end
  return t
end

local function constexpr(c, fnid)
  if c.kind == "nil" then return "lnc_nilv()" end
  if c.kind == "bool" then return "lnc_boolv(" .. (c.value and 1 or 0) .. ")" end
  if c.kind == "int" then return "lnc_intv(" .. c_int(c.text) .. ")" end
  if c.kind == "num" then return "lnc_numv(" .. c_num(c) .. ")" end
  if c.kind == "str" then
    return string.format("lnc_newstr(S, %s, %d)", cstring(c.value), #c.value)
  end
  error("unknown constant kind " .. tostring(c.kind))
end

local function fnname(id) return "lnc_fn" .. id end

-- Source identity of a closure created at an entry point (the same fields
-- the CLOSURE instruction sets), for debug.getinfo/debug.traceback.
local function setmeta(varexpr, fid)
  local irfn = M._functions and M._functions[fid + 1]
  if not irfn then return "" end
  return string.format(
    "((lnc_closure *)(%s).u.gc)->source = %s; ((lnc_closure *)(%s).u.gc)->linedefined = %d;",
    varexpr, cstring(irfn.source or "?"), varexpr, irfn.line or 0)
end
local function kname(id) return "lnc_k" .. id end

-- Constant pools -----------------------------------------------------------
-- The machine code is shared between runtime states; the constants are not
-- (a string belongs to one state's heap).  The runtime keeps one pool set per
-- state (lnc_aot_pool), so one executable runs the same AOT program on any
-- number of independent states and frees each state's pools at close.
-- Constant pools are created on first use of each function: a state that
-- runs a few functions does not pay for every pool of the program.  The pools
-- are per state (lnc_aot_pool), so each state creates exactly the pools of the
-- functions it runs; the constants keep their identity (strings are interned
-- per state, so the same constant is the same object whenever it is created).
local function pool_init(id) return "lnc_pool" .. id end
local function emit_pool_init(w, fn, npool)
  w(string.format("static void %s(lnc_state *S) {", pool_init(fn.id)))
  w(string.format("  lnc_value *k = lnc_aot_pool(S, %d, %d, %d);", fn.id, npool, #fn.consts + 1))
  for i, c in ipairs(fn.consts) do
    w(string.format("  k[%d] = %s;", i, constexpr(c, fn.id)))
  end
  w("}")
end

local function sig(fn)
  return string.format(
    "static int %s(lnc_state *S, lnc_closure *cl, lnc_value *args, int nargs, lnc_value *out, int outcap)",
    fnname(fn.id))
end

local ARITH_RT = {
  ADD = "lnc_add", SUB = "lnc_sub", MUL = "lnc_mul", DIV = "lnc_div",
  IDIV = "lnc_idiv", MOD = "lnc_mod", POW = "lnc_pow", BAND = "lnc_band",
  BOR = "lnc_bor", BXOR = "lnc_bxor", SHL = "lnc_shl", SHR = "lnc_shr",
  UNM = "lnc_unm", BNOT = "lnc_bnot", LEN = "lnc_len",
}

-- Binary arithmetic opcodes whose runtime error picks the bad operand.
local ARITH2 = {
  ADD = true, SUB = true, MUL = true, DIV = true, IDIV = true, MOD = true,
  POW = true, BAND = true, BOR = true, BXOR = true, SHL = true, SHR = true,
}

local function emit_function(fn, out, opts)
  local w = function(s) out[#out + 1] = s end
  -- Type-proven specializations are optimizations: -O0 emits the generic
  -- checked path for every operation.
  local specialize = (opts.optimize or 1) >= 1
  -- Register windows live on the runtime's shared value stack, so
  -- all-results calls can expand beyond the static frame size.  The
  -- trailing margin is therefore zero: nslots is the static bound, the
  -- stack is the dynamic one.
  local framesize = fn.nslots
  w(sig(fn) .. " {")
  if fn.is_vararg then
    w(string.format("  int extra_ = nargs - %d; if (extra_ < 0) extra_ = 0;", fn.params))
    w(string.format("  int fsize_ = %d + extra_;", framesize))
    w("  lnc_value *r = lnc_stack_alloc(S, fsize_);")
  else
    w(string.format("  lnc_value *r = lnc_stack_alloc(S, %d);", framesize))
  end
  if fn.has_cells then
    -- Cells are indexed by local slot only: the static size is exact
    -- even for vararg functions (no VLA in generated code).
    w(string.format("  lnc_upval *cells[%d];", framesize > 0 and framesize or 1))
  end
  w("  lnc_frame fr;")
  if fn.needs_top then w("  int top = 0;") end
  w("  (void)cl; (void)args; (void)nargs; (void)out; (void)outcap;")
  if fn.needs_top then w("  (void)top;") end
  if fn.is_vararg then
    w("  lnc_initregs(r, fsize_);")
  else
    w(string.format("  lnc_initregs(r, %d);", framesize))
  end
  w(string.format("  lnc_setparams(r, %d, args, nargs);", fn.params))
  if fn.has_cells then w("  memset(cells, 0, sizeof(cells));") end
  if fn.has_cells then
    local ncell = framesize > 0 and framesize or 1
    if fn.is_vararg then
      w(string.format("  lnc_pushframe(S, &fr, r, fsize_, cells, %d);", ncell))
    else
      w(string.format("  lnc_pushframe(S, &fr, r, %d, cells, %d);", framesize, ncell))
    end
  else
    if fn.is_vararg then
      w("  lnc_pushframe(S, &fr, r, fsize_, NULL, 0);")
    else
      w(string.format("  lnc_pushframe(S, &fr, r, %d, NULL, 0);", framesize))
    end
  end
  -- Identity of the running function for debug.getinfo/debug.traceback.
  w("  fr.cl = cl;")
  -- The pool of this function for this state: machine code is shared, the
  -- constants are not.  Native Dynamic keeps process-wide static pools (the
  -- module is bound to its host state by design).
  local k = opts.dynamic and kname(fn.id) or "K"
  if not opts.dynamic and #fn.consts > 0 then
    w(string.format("  if (!S->aot_pools || !S->aot_pools[%d]) %s(S);", fn.id, pool_init(fn.id)))
    w(string.format("  lnc_value *K = S->aot_pools[%d];", fn.id))
  end
  if fn.env_slot then w(string.format("  r[%d] = lnc_tablev(S->globals);", fn.env_slot)) end

  -- Entry hook: a tail call already announced itself, so the callee must
  -- not announce a call event again (the reference emits 'tail call').
  w("  if (S->hooktail) S->hooktail = 0; else if (S->hookmask) lnc_hook_call(S);")

  local lastline = nil
  local function setwhere(instr)
    if instr.line then
      -- Every may-fail instruction records its position: a callee or a
      -- metamethod overwrites S->where, so deduplicating by line here made an
      -- error inside a later call report the last failing line of a callee.
      w(string.format("  S->where = %s;", cstring(fn.source:gsub("^[@=]", "") .. ":" .. instr.line)))
      -- A name tracked for the previous instruction must not leak into an
      -- error raised by this one.
      w("  S->varinfo = NULL;")
      -- Line and count hooks fire when the current source line changes.
      if instr.line ~= lastline then
        lastline = instr.line
        w(string.format("  if (S->hookmask) lnc_hook_line(S, %d);", instr.line))
      end
    end
  end

  -- Names of the values in each register, for the variable detail of type
  -- errors ("(field 'x')", L-010).  A linear approximation of the
  -- reference's getobjname, tracked within a basic block and reset at
  -- every block boundary.
  local function const_str(k)
    local c = fn.consts and fn.consts[k]
    return c and c.kind == "str" and c.value or nil
  end
  -- One origin map per function: a register keeps its name across block
  -- boundaries (the reference resolves names per instruction, not per block).
  local origin = {}
  local function block_varinfos(block)
    local instrs = block.instrs
    local map = {}
    -- Registers holding a merged and/or value: the reference's TESTSET is
    -- opaque to its error-name algorithm, so these have no name.
    if block.opaque then
      for reg in pairs(block.opaque) do origin[reg] = nil end
    end
    local current_seq
    -- A slot's name at an instruction: the innermost declaration whose live
    -- range contains it.  Slots are reused by later scopes, so the last
    -- declaration that used a slot is not necessarily the visible one.
    local function slot_name_at(reg, seq)
      local best
      if seq then
        for _, rg in ipairs(fn.local_ranges or {}) do
          if rg.slot == reg and rg.start_seq <= seq and seq < (rg.end_seq or math.huge) then
            if not best or rg.start_seq > best.start_seq then best = rg end
          end
        end
      end
      return best and best.name or nil
    end
    local function reg_origin(reg)
      -- Like the reference's getobjname: an active local in the slot wins
      -- over any tracked origin (it is the register's declared identity).
      local sn = slot_name_at(reg, current_seq)
      if sn and sn ~= "" then return sn, "local" end
      local o = origin[reg]
      if o then return o.name, o.what end
      sn = fn.slotnames and fn.slotnames[reg]
      if sn and sn ~= "" then return sn, "local" end
      return nil
    end
    -- the register a value ultimately came from (through moves)
    local function reg_source(reg)
      local o = origin[reg]
      if o and o.src then return o.src end
      return reg
    end
    local function pick(reg)
      local name, what = reg_origin(reg)
      return name and { name = name, what = what, src = reg_source(reg) } or nil
    end
    for idx, instr in ipairs(instrs) do
      local op = instr.op
      current_seq = instr.seq
      if ir.may_fail(op) then
        -- Binary arithmetic: the runtime names the operand that is not a
        -- number, so both names travel (separated by \1) when both exist.
        if ARITH2[op] and instr.a and instr.b then
          local n1, w1 = reg_origin(instr.a)
          local n2, w2 = reg_origin(instr.b)
          if n1 and n2 then
            map[idx] = w1 .. " '" .. n1 .. "'\1" .. w2 .. " '" .. n2 .. "'"
          end
        end
        if not map[idx] then
          local regs = {}
          for _, key in ipairs({ "a", "b", "obj", "table", "key", "value", "src", "base", "cond" }) do
            if instr[key] then regs[#regs + 1] = instr[key] end
          end
          for _, reg in ipairs(regs) do
            local name, what = reg_origin(reg)
            if name then map[idx] = what .. " '" .. name .. "'"; break end
          end
        end
      end
      if instr.dst then origin[instr.dst] = nil end
      if op == "LOADK" and instr.from then
        -- A folded MOVE: the constant replaced the value, but the register
        -- it came from still names it for error details.
        origin[instr.dst] = pick(instr.from)
      elseif op == "MOVE" then
        origin[instr.dst] = pick(instr.src)
      elseif op == "GETFIELD" then
        local k = const_str(instr.k)
        -- A field of the real _ENV is a global (the main chunk keeps _ENV
        -- in a register, nested functions in an upvalue; both trace to it).
        -- A table field that happens to be called _ENV is not the
        -- environment, and a method lookup is a method, not a field.
        local oname, owhat = reg_origin(instr.obj)
        local what
        if oname == "_ENV" and owhat ~= "field" then what = "global"
        elseif instr.method then what = "method"
        else what = "field" end
        origin[instr.dst] = k and { name = k, what = what, recv = reg_source(instr.obj) } or nil
      elseif op == "GETTABUP" then
        local k = const_str(instr.k)
        local uv = fn.upvalues and fn.upvalues[instr.index]
        origin[instr.dst] = k and { name = k, what = uv and uv.name == "_ENV" and "global" or "field" } or nil
      elseif op == "GETUPVAL" then
        local uv = fn.upvalues and fn.upvalues[instr.index]
        origin[instr.dst] = uv and uv.name and { name = uv.name, what = "upvalue" } or nil
      elseif op == "SELF" then
        local k = const_str(instr.k)
        origin[instr.dst] = k and { name = k, what = "method" } or nil
        origin[instr.dst + 1] = pick(instr.obj)
      elseif op == "NEWCELL" then
        origin[instr.dst] = instr.src and pick(instr.src) or nil
      elseif op == "GETCELL" then
        origin[instr.dst] = pick(instr.cell)
      elseif op == "SETCELL" then
        origin[instr.cell] = pick(instr.src)
      elseif op == "CALL" or op == "TAILCALL" then
        -- Results of a call have no name: the register no longer holds the
        -- callee.  (The detail of the call itself was already emitted.)
        local base = instr.base or 0
        local n = instr.nres
        local last = base
        if n and n > 1 then last = base + n - 1
        elseif not n or n < 0 then last = (fn.nslots or base + 1) - 1 end
        for reg = base, last do origin[reg] = nil end
      end
    end
    return map
  end

  -- Origins are tracked in execution order (reverse postorder from the
  -- entry block), not in block-storage order: a branch that assigns a
  -- register must be scanned before the join that clears it.
  local order = {}
  do
    local function succs(block)
      local out = {}
      if block.next then out[#out + 1] = block.next end
      for _, instr in ipairs(block.instrs) do
        if instr.target then out[#out + 1] = instr.target end
      end
      return out
    end
    local entry = fn.blocks[1]
    local seen, post = { [entry] = true }, {}
    local stack = { { entry, 1, succs(entry) } }
    while #stack > 0 do
      local top = stack[#stack]
      local succ, i = top[3], top[2]
      if i <= #succ then
        top[2] = i + 1
        local s = succ[i]
        if not seen[s] then
          seen[s] = true
          stack[#stack + 1] = { s, 1, succs(s) }
        end
      else
        post[#post + 1] = top[1]
        stack[#stack] = nil
      end
    end
    for i = #post, 1, -1 do order[#order + 1] = post[i] end
  end
  local varinfos_by_id = {}
  for _, block in ipairs(order) do
    varinfos_by_id[block.id] = block_varinfos(block)
  end

  for _, block in ipairs(fn.blocks) do
    w(string.format("L%d: ;", block.id))
    local varinfos = varinfos_by_id[block.id] or {}
    for idx, instr in ipairs(block.instrs) do
      local op = instr.op
      setwhere(instr)
      if varinfos[idx] then
        w(string.format("  S->varinfo = %s;", cstring(varinfos[idx])))
      elseif ir.may_fail(op) then
        -- The detail is per instruction: a stale name from a previous one
        -- must not be reported for an error that has no name.
        w("  S->varinfo = NULL;")
      end
      if op == "MOVE" then
        w(string.format("  r[%d] = r[%d];", instr.dst, instr.src))
      elseif op == "LOADK" then
        w(string.format("  r[%d] = %s[%d];", instr.dst, k, instr.k))
      elseif op == "LOADNIL" then
        w(string.format("  r[%d] = lnc_nilv();", instr.dst))
      elseif op == "NEWTABLE" then
        w(string.format("  r[%d] = lnc_newtable(S);", instr.dst))
      elseif op == "GETTABLE" then
        w(string.format("  r[%d] = lnc_gettable(S, r[%d], r[%d]);", instr.dst, instr.obj, instr.key))
      elseif op == "SETTABLE" then
        w(string.format("  lnc_settable(S, r[%d], r[%d], r[%d]);", instr.table, instr.key, instr.value))
      elseif op == "GETFIELD" then
        w(string.format("  r[%d] = lnc_getfield(S, r[%d], %s[%d]);", instr.dst, instr.obj, k, instr.k))
      elseif op == "SETFIELD" then
        w(string.format("  lnc_setfield(S, r[%d], %s[%d], r[%d]);", instr.obj, k, instr.k, instr.src))
      elseif op == "GETUPVAL" then
        w(string.format("  r[%d] = cl->upvals[%d]->v;", instr.dst, instr.index - 1))
      elseif op == "SETUPVAL" then
        w(string.format("  cl->upvals[%d]->v = r[%d];", instr.index - 1, instr.src))
      elseif op == "NEWCELL" then
        local src = instr.src and string.format("r[%d]", instr.src) or "lnc_nilv()"
        w(string.format("  cells[%d] = lnc_newupval(S, %s);", instr.dst, src))
      elseif op == "GETCELL" then
        w(string.format("  r[%d] = cells[%d]->v;", instr.dst, instr.cell))
      elseif op == "SETCELL" then
        w(string.format("  cells[%d]->v = r[%d];", instr.cell, instr.src))
      elseif op == "CLOSURE" then
        local target = M._functions[instr.fid + 1]
        local nup = target and #target.upvalues or 0
        w(string.format("  { lnc_closure *nc = (lnc_closure *)lnc_newclosure(S, %s, %d).u.gc;",
          fnname(instr.fid), nup))
        for i, uv in ipairs(target.upvalues) do
          if uv.from_local ~= nil then
            w(string.format("    nc->upvals[%d] = cells[%d];", i - 1, uv.from_local))
          else
            w(string.format("    nc->upvals[%d] = cl->upvals[%d];", i - 1, uv.from_upvalue - 1))
          end
        end
        w(string.format("    nc->source = %s; nc->linedefined = %d;",
          cstring(target.source or "?"), target.line or 0))
        w(string.format("    nc->nparams = %d; nc->isvararg = %d;",
          target.params or 0, target.is_vararg and 1 or 0))
        if nup > 0 then w(string.format("    nc->upnames = lnc_upn%d;", instr.fid)) end
        w(string.format("    nc->localnames = lnc_ln%d; nc->nslots = %d;",
          instr.fid, target and target.nslots or 0))
        w(string.format("    r[%d] = lnc_closurev(nc); }", instr.dst))
      elseif ARITH_RT[op] then
        local spec = specialize and types.classify(instr) or nil
        if spec == "int-arithmetic" and (op == "ADD" or op == "SUB" or op == "MUL") then
          local sym = op == "ADD" and "+" or op == "SUB" and "-" or "*"
          w(string.format("  r[%d] = lnc_intv((int64_t)((uint64_t)r[%d].u.i %s (uint64_t)r[%d].u.i));",
            instr.dst, instr.a, sym, instr.b))
        elseif spec == "int-arithmetic" and (op == "BAND" or op == "BOR" or op == "BXOR") then
          local sym = op == "BAND" and "&" or op == "BOR" and "|" or "^"
          w(string.format("  r[%d] = lnc_intv((int64_t)((uint64_t)r[%d].u.i %s (uint64_t)r[%d].u.i));",
            instr.dst, instr.a, sym, instr.b))
        elseif spec == "int-arithmetic" and op == "UNM" then
          w(string.format("  r[%d] = lnc_intv((int64_t)(0 - (uint64_t)r[%d].u.i));", instr.dst, instr.a))
        elseif op == "UNM" or op == "BNOT" or op == "LEN" then
          w(string.format("  r[%d] = %s(S, r[%d]);", instr.dst, ARITH_RT[op], instr.a))
        else
          w(string.format("  r[%d] = %s(S, r[%d], r[%d]);", instr.dst, ARITH_RT[op], instr.a, instr.b))
        end
      elseif op == "NOT" then
        w(string.format("  r[%d] = lnc_boolv(!lnc_truthy(r[%d]));", instr.dst, instr.a))
      elseif op == "EQ" then
        if specialize and types.classify(instr) == "int-comparison" then
          w(string.format("  r[%d] = lnc_boolv(r[%d].u.i == r[%d].u.i);", instr.dst, instr.a, instr.b))
        else
          w(string.format("  r[%d] = lnc_boolv(lnc_equal(S, r[%d], r[%d]));", instr.dst, instr.a, instr.b))
        end
      elseif op == "LT" then
        if specialize and types.classify(instr) == "int-comparison" then
          w(string.format("  r[%d] = lnc_boolv(r[%d].u.i < r[%d].u.i);", instr.dst, instr.a, instr.b))
        else
          w(string.format("  r[%d] = lnc_boolv(lnc_lt(S, r[%d], r[%d]));", instr.dst, instr.a, instr.b))
        end
      elseif op == "LE" then
        if specialize and types.classify(instr) == "int-comparison" then
          w(string.format("  r[%d] = lnc_boolv(r[%d].u.i <= r[%d].u.i);", instr.dst, instr.a, instr.b))
        else
          w(string.format("  r[%d] = lnc_boolv(lnc_le(S, r[%d], r[%d]));", instr.dst, instr.a, instr.b))
        end
      elseif op == "CONCAT" then
        w(string.format("  r[%d] = lnc_concat(S, r[%d], r[%d]);", instr.dst, instr.a, instr.b))
      elseif op == "JMP" then
        if instr.close_to then
          setwhere(instr)
          w(string.format("  lnc_close_to(S, &fr, %d);", instr.close_to))
        end
        w("  if (S->hookmask) lnc_hook_count(S);")
        w(string.format("  goto L%d;", instr.target.id))
      elseif op == "JMPIF" then
        w("  if (S->hookmask) lnc_hook_count(S);")
        w(string.format("  if (lnc_truthy(r[%d])) goto L%d;", instr.cond, instr.target.id))
      elseif op == "JMPIFNOT" then
        w("  if (S->hookmask) lnc_hook_count(S);")
        w(string.format("  if (!lnc_truthy(r[%d])) goto L%d;", instr.cond, instr.target.id))
      elseif op == "CALL" then
        if instr.callname then
          w(string.format("  S->callname = %s; S->callwhat = %s; S->calltail = 0;",
            cstring(instr.callname), cstring(instr.callwhat or "")))
        end
        local nargs = instr.nargs >= 0 and tostring(instr.nargs)
          or string.format("top - %d - 1", instr.base)
        w(string.format("  { int n_ = lnc_call(S, &r[%d], %s, %d); (void)n_;", instr.base, nargs, instr.nres))
        if instr.nres == -1 then w(string.format("    top = %d + n_;", instr.base)) end
        w("  }")
      elseif op == "TAILCALL" then
        if instr.callname then
          w(string.format("  S->callname = %s; S->callwhat = %s; S->calltail = 1;",
            cstring(instr.callname), cstring(instr.callwhat or "")))
        end
        local nargs = instr.nargs >= 0 and tostring(instr.nargs)
          or string.format("top - %d - 1", instr.base)
        w("  if (S->hookmask) { lnc_hook_tail(S); S->hooktail = 1; }")
        w("  S->tailwhere = S->where;")
        w(string.format("  lnc_tailcall(S, &r[%d], %s);", instr.base, nargs))
        w("  S->tailframe = fr; S->tailframe_valid = 1;")
        -- The callee runs later, from the trampoline: it consumes
        -- S->hooktail at its entry (or the trampoline does, for a C
        -- function).  Clearing it here made the suppression dead code.
        w("  lnc_popframe(S, &fr);")
        w("  return -1;")
      elseif op == "RETURN" then
        local count = instr.n >= 0 and tostring(instr.n) or string.format("top - %d", instr.base)
        w("  if (S->hookmask) lnc_hook_return(S);")
        -- Pop before copying: with all-results returns the destination
        -- window can extend over this frame's own register area.
        w("  lnc_popframe(S, &fr);")
        w(string.format("  return lnc_return(out, outcap, &r[%d], %s);", instr.base, count))
      elseif op == "VARARG" then
        w(string.format("  { int n_ = lnc_vararg(S, args, nargs, %d, &r[%d], %d, (fsize_ - %d)); (void)n_;",
          fn.params, instr.dst, instr.n, instr.dst))
        if instr.n == -1 then w(string.format("    top = %d + n_;", instr.dst)) end
        w("  }")
      elseif op == "FORPREP" then
        w(string.format("  if (!lnc_forprep(S, &r[%d])) goto L%d;", instr.base, instr.target.id))
      elseif op == "FORLOOP" then
        w("  if (S->hookmask) lnc_hook_count(S);")
        w(string.format("  if (lnc_fornext(S, &r[%d])) goto L%d;", instr.base, instr.target.id))
      elseif op == "SETLIST" then
        local count = instr.count >= 0 and tostring(instr.count) or string.format("top - %d", instr.base)
        w(string.format("  lnc_setlist(S, r[%d], %d, &r[%d], %s);", instr.table, instr.start, instr.base, count))
      elseif op == "TBC" then
        w(string.format("  lnc_tbc_register(S, &fr, %d, %d);", instr.slot, instr.iscell and 1 or 0))
      elseif op == "CLOSE" then
        w(string.format("  lnc_close_to(S, &fr, %d);", instr.level))
      elseif op == "SCRUB" then
        if instr.count == 1 then
          w(string.format("  r[%d] = lnc_nilv();", instr.base))
        else
          w(string.format("  { int i_; for (i_ = 0; i_ < %d; i_++) r[%d + i_] = lnc_nilv(); }",
            instr.count, instr.base))
        end
      elseif op == "SCRUBCELL" then
        -- The local left its scope: its cell must stop being a GC root from
        -- this frame (closures that still capture it keep their reference).
        w(string.format("  cells[%d] = NULL;", instr.slot))
      else
        error("C backend: unhandled IR opcode " .. tostring(op))
      end
    end
    if block.next and block.next.id ~= block.id + 1 then
      w("  if (S->hookmask) lnc_hook_count(S);")
      w(string.format("  goto L%d;", block.next.id))
    end
  end
  w("  lnc_popframe(S, &fr);")
  w("  return 0;")
  w("}")
end

-- Only the headers the generated unit actually uses are included: parsing
-- math.h and string.h in every tiny Native Dynamic chunk was a measurable
-- part of the cc cost.  luanc_rt.h already includes stdio.h.
local function generated_includes(lowered, fns, w)
  local uses_memset, uses_math = false, false
  for _, fn in ipairs(fns) do
    if fn.has_cells then uses_memset = true end
    for _, c in ipairs(fn.consts or {}) do
      if c.kind == "num" and (c.value == math.huge or c.value ~= c.value) then
        uses_math = true
      end
    end
  end
  if uses_memset then w("#include <string.h>") end
  if uses_math then w("#include <math.h>") end
end

function M.emit(lowered, opts)
  opts = opts or {}
  M._functions = lowered.functions
  local out = {}
  local w = function(s) out[#out + 1] = s end
  w("/* Generated by LuaNC (Lua Native Compiler). Do not edit. */")
  w("/* source: " .. tostring(lowered.source) .. " */")
  w('#include "luanc_rt.h"')
  generated_includes(lowered, lowered.functions, w)
  w("")
  for _, fn in ipairs(lowered.functions) do w(sig(fn) .. ";") end
  w("")
  -- Upvalue names, for debug.getupvalue: one static array per function that
  -- has upvalues (emitted before any definition that may create it).
  for _, fn in ipairs(lowered.functions) do
    if fn.upvalues and #fn.upvalues > 0 then
      local names = {}
      for i, uv in ipairs(fn.upvalues) do names[i] = cstring(uv.name or "") end
      w(string.format("static const char *const lnc_upn%d[] = { %s };",
        fn.id, table.concat(names, ", ")))
    end
  end
  -- Register names, for debug.getlocal (NULL-terminated; one entry per slot).
  for _, fn in ipairs(lowered.functions) do
    local names = {}
    for i = 0, (fn.nslots or 0) - 1 do names[i + 1] = cstring((fn.slotnames or {})[i] or "") end
    names[#names + 1] = "NULL"
    w(string.format("static const char *const lnc_ln%d[] = { %s };",
      fn.id, table.concat(names, ", ")))
  end
  if opts.interop then w('#include "luanc/lnc_host.h"') end
  w("")
  if opts.dynamic then
    -- Native Dynamic pools are process-wide statics bound to the host state:
    -- they are initialized once, eagerly (documented limitation).
    w("static void lnc_init_constants(lnc_state *S) {")
    for _, fn in ipairs(lowered.functions) do
      if #fn.consts > 0 then
        w(string.format("  lnc_value *k%d = lnc_aot_pool(S, %d, %d, %d);",
          fn.id, fn.id, #lowered.functions, #fn.consts + 1))
        for i, c in ipairs(fn.consts) do
          w(string.format("  k%d[%d] = %s;", fn.id, i, constexpr(c, fn.id)))
        end
      end
    end
    w("}")
    w("")
  else
    for _, fn in ipairs(lowered.functions) do
      if #fn.consts > 0 then emit_pool_init(w, fn, #lowered.functions) end
    end
    w("")
  end
  for _, fn in ipairs(lowered.functions) do
    emit_function(fn, out, opts)
    w("")
  end
  w("int main(int argc, char **argv) {")
  w("  lnc_state *S = lnc_newstate();")
  w("  int code;")
  w("  lnc_openlibs(S);")
  if opts.interop then w("  lnc_interop_open(S);") end
  w("  lnc_setargs(S, argc, argv);")
  if opts.dynamic then w("  lnc_init_constants(S);") end
  for _, mod in ipairs(lowered.modules or {}) do
    w(string.format("  { lnc_value m_ = lnc_newclosure(S, %s, 0);", fnname(mod.fnid)))
    w("    " .. setmeta("m_", mod.fnid))
    w(string.format("    lnc_register_module(S, %s, m_);", cstring(mod.name)))
    for _, alias in ipairs(mod.aliases or {}) do
      w(string.format("    lnc_register_module(S, %s, m_);", cstring(alias)))
    end
    w("  }")
  end
  w("  {")
  w("    lnc_value base[2];")
  w(string.format("    base[0] = lnc_newclosure(S, %s, 0);", fnname(lowered.functions[1].id)))
  w("    " .. setmeta("base[0]", lowered.functions[1].id))
  w("    lnc_callmain(S, base, 0, 0);")
  w("  }")
  w("  fflush(stdout);")
  w("  code = S->exit_code;")
  w("  lnc_closestate(S);")
  w("  return code;")
  w("}")
  return table.concat(out, "\n") .. "\n"
end

-- Separate compilation: one translation unit per module -----------------
--
-- The driver records `lowered.units` in module order (the entry module
-- first, `name = nil`).  Each unit exports
--
--   void      lnc_unit_<i>_init(lnc_state *S);  -- constant pools as roots
--   lnc_value lnc_unit_<i>_open(lnc_state *S);  -- module loader closure
--
-- and the entry unit also defines main(), which initializes every unit and
-- registers every module before running the main chunk.  A unit depends on
-- nothing but the runtime ABI, so it can be compiled and cached alone.

local function unit_init(i) return "lnc_unit_" .. i .. "_init" end
local function unit_open(i) return "lnc_unit_" .. i .. "_open" end

local function emit_unit(lowered, fns, index, units, opts)
  local out = {}
  local w = function(s) out[#out + 1] = s end
  -- CLOSURE emission resolves the target function's upvalue layout by id.
  M._functions = lowered.functions
  w("/* source: " .. tostring(lowered.source) .. " (unit " .. index .. ") */")
  w('#include "luanc_rt.h"')
  generated_includes(lowered, fns, w)
  w("")
  for _, fn in ipairs(fns) do w(sig(fn) .. ";") end
  w("")
  -- Upvalue and register names are per function.  In separate compilation a
  -- CLOSURE of one unit can create a function of another, so the arrays have
  -- external linkage: each unit defines its own functions' arrays and
  -- declares the ones it references from elsewhere.
  do
    local in_unit = {}
    for _, fn in ipairs(fns) do in_unit[fn.id] = true end
    local referenced = {}
    for _, fn in ipairs(fns) do
      for _, block in ipairs(fn.blocks) do
        for _, instr in ipairs(block.instrs) do
          if instr.op == "CLOSURE" and not in_unit[instr.fid] then referenced[instr.fid] = true end
        end
      end
    end
    local ids = {}
    for fid in pairs(referenced) do ids[#ids + 1] = fid end
    table.sort(ids)
    for _, fid in ipairs(ids) do
      w(string.format("extern const char *const lnc_upn%d[];", fid))
      w(string.format("extern const char *const lnc_ln%d[];", fid))
    end
    for _, fn in ipairs(fns) do
      if fn.upvalues and #fn.upvalues > 0 then
        local names = {}
        for i, uv in ipairs(fn.upvalues) do names[i] = cstring(uv.name or "") end
        w(string.format("const char *const lnc_upn%d[] = { %s };", fn.id, table.concat(names, ", ")))
      end
    end
    for _, fn in ipairs(fns) do
      local names = {}
      for i = 0, (fn.nslots or 0) - 1 do names[i + 1] = cstring((fn.slotnames or {})[i] or "") end
      names[#names + 1] = "NULL"
      w(string.format("const char *const lnc_ln%d[] = { %s };", fn.id, table.concat(names, ", ")))
    end
    w("")
  end
  if opts.interop then w('#include "luanc/lnc_host.h"') end
  local has_pools = false
  for _, fn in ipairs(fns) do
    if #fn.consts > 0 then has_pools = true end
  end
  local any_pools = false
  for _, fn in ipairs(lowered.functions) do
    if #fn.consts > 0 then any_pools = true end
  end
  local dynamic = opts.dynamic
  if dynamic then
    -- Native Dynamic: the module is bound to its host state, so the pools
    -- stay process-wide static arrays (documented limitation).
    for _, fn in ipairs(fns) do
      if #fn.consts > 0 then
        w(string.format("static lnc_value %s[%d];", kname(fn.id), #fn.consts + 1))
      end
    end
  end
  w("")
  if dynamic then
    w(string.format("void %s(lnc_state *S) {", unit_init(index)))
    for _, fn in ipairs(fns) do
      if #fn.consts > 0 then
        w(string.format("  lnc_addroot(S, %s, %d);", kname(fn.id), #fn.consts + 1))
        for i, c in ipairs(fn.consts) do
          w(string.format("  %s[%d] = %s;", kname(fn.id), i, constexpr(c, fn.id)))
        end
      end
    end
    w("}")
  else
    for _, fn in ipairs(fns) do
      if #fn.consts > 0 then emit_pool_init(w, fn, #lowered.functions) end
    end
    -- Empty, but kept: hosts and tests may call the unit init by name.
    w(string.format("void %s(lnc_state *S) { (void)S; }", unit_init(index)))
  end
  w("")
  if index == 0 then
    for j = 1, #units do
      w(string.format("void %s(lnc_state *S);", unit_init(j - 1)))
      if j > 1 then w(string.format("lnc_value %s(lnc_state *S);", unit_open(j - 1))) end
    end
    w("")
  end
  for _, fn in ipairs(fns) do
    emit_function(fn, out, opts)
    w("")
  end
  if index > 0 then
    w(string.format("lnc_value %s(lnc_state *S) {", unit_open(index)))
    -- `units` is 1-based like every Lua array; `index` is the C-side 0-based
    -- unit number.
    w(string.format("  lnc_value m_ = lnc_newclosure(S, %s, 0);", fnname(units[index + 1].fnid)))
    w("  " .. setmeta("m_", units[index + 1].fnid))
    w("  return m_;")
    w("}")
    w("")
  elseif opts.dynamic then
    -- Native Dynamic module entry (G4.3): the host executable exports the
    -- runtime symbols, so this shared object only builds closures on the
    -- host state - one heap, one GC, one globals table.  The entry convention
    -- is the loader's: the source is compiled as `local _ENV = ... return
    -- function(...) <chunk> end` (--load-chunk in the CLI), so calling it
    -- with the environment returns the loaded chunk.
    w('const char *lnc_dynabi(void) { return "' .. M.DYNABI .. '"; }')
    w('const char *lnc_dynruntime(void) { return "' .. M.runtime_signature() .. '"; }')
    w("")
    w("void lnc_dyninit(lnc_state *S) {")
    w("  " .. unit_init(0) .. "(S);")
    w("}")
    w("")
    w("int lnc_dynopen(lnc_state *S, lnc_value env, lnc_value *out) {")
    w("  lnc_value base[2];")
    w(string.format("  base[0] = lnc_newclosure(S, %s, 0);", fnname(units[1].fnid)))
    w("  " .. setmeta("base[0]", units[1].fnid))
    w("  base[1] = env;")
    w("  lnc_call(S, base, 1, 1);")
    w("  *out = base[0];")
    w("  return base[0].tag == LNC_TFUNC ? 0 : 1;")
    w("}")
    w("")
  else
    -- The program as a function of the state: a host (or a test) can run the
    -- same AOT code on several independent states, in any order.
    w("int lnc_aot_run(lnc_state *S) {")
    -- Register every compiled module name (including require aliases of the
    -- same source unit) from lowered.modules, not only the unit's primary.
    for _, mod in ipairs(lowered.modules or {}) do
      for j = 2, #units do
        local u = units[j]
        if mod.fnid >= u.fnid and mod.fnid < u.fnid + (u.count or 1) then
          w(string.format("  { lnc_value m_ = %s(S);", unit_open(j - 1)))
          w(string.format("    lnc_register_module(S, %s, m_);", cstring(mod.name)))
          for _, alias in ipairs(mod.aliases or {}) do
            w(string.format("    lnc_register_module(S, %s, m_);", cstring(alias)))
          end
          w("  }")
          break
        end
      end
    end
    w("  {")
    w("    lnc_value base[2];")
    w(string.format("    base[0] = lnc_newclosure(S, %s, 0);", fnname(lowered.functions[1].id)))
    w("    " .. setmeta("base[0]", lowered.functions[1].id))
    w("    lnc_callmain(S, base, 0, 0);")
    w("  }")
    w("  return S->exit_code;")
    w("}")
    w("")
    if not opts.embed then
      w("int main(int argc, char **argv) {")
      w("  lnc_state *S = lnc_newstate();")
      w("  int code;")
      w("  lnc_openlibs(S);")
      if opts.interop then w("  lnc_interop_open(S);") end
      w("  lnc_setargs(S, argc, argv);")
      w("  code = lnc_aot_run(S);")
      w("  fflush(stdout);")
      w("  lnc_closestate(S);")
      w("  return code;")
      w("}")
    end
  end
  return table.concat(out, "\n") .. "\n"
end

-- Returns { { name = <module name or nil>, code = <C text> }, ... }.
function M.units(lowered, opts)
  local units = lowered.units
  if (not units or #units <= 1) and not (opts and opts.dynamic) then
    return { { name = nil, code = M.emit(lowered, opts) } }
  end
  units = units or { { name = nil, fnid = 0, count = #lowered.functions } }
  local out = {}
  for index, u in ipairs(units) do
    local fns = {}
    for _, fn in ipairs(lowered.functions) do
      if fn.id >= u.fnid and fn.id < u.fnid + u.count then fns[#fns + 1] = fn end
    end
    out[index] = { name = u.name, code = emit_unit(lowered, fns, index - 1, units, opts) }
  end
  return out
end

return M
