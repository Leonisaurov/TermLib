-- Direct x86-64 backend for Native Dynamic loading.
--
-- Lowers verified IR into native SysV x86-64 machine code that calls the
-- runtime helpers through a data-resident pointer table.  The result is a
-- self-contained blob mapped by the runtime (no C compiler and no shared
-- library are involved).  Semantics mirror backend/c/emit.lua: every IR
-- operation maps to a concrete runtime call, control flow is native
-- jumps, and the frame/cell/error metadata is identical.

local ir = require("luanc.ir.ir")
local diagnostics = require("luanc.frontend.diagnostics")
local asm_mod = require("luanc.backend.x64.asm")
local prof = require("luanc.profile")
local A = asm_mod
local R = asm_mod.R

local M = {}

local floor = math.floor
local char = string.char
local string_pack = string.pack

local U64_SMALL = {}
for i = 0, 512 do
  U64_SMALL[i] = asm_mod.u32(i) .. "\0\0\0\0"
end
local function u64num(v)
  if type(v) == "number" and v == floor(v) and v >= 0 and v <= 512 then
    return U64_SMALL[v]
  end
  local lo = v % 4294967296
  local hi = floor(v / 4294967296) % 4294967296
  return asm_mod.u32(lo) .. asm_mod.u32(hi)
end

-- Helper indices: must match lnc_jit_helpers[] in luanc_rt.c exactly.
local H = {
  initregs = 0, setparams = 1, stack_alloc = 2, pushframe = 3,
  popframe = 4, setframecl = 5, setenv = 6, entry_hook = 7,
  hook_count = 8, setwhere = 9, varinfo = 10, zerocells = 11,
  move = 12, loadstr = 13, loadint = 14, loadnumbits = 15,
  loadbool = 16, loadnil = 17, newtable = 18, gettable = 19,
  settable = 20, getfield = 21, setfield = 22, getupval = 23,
  setupval = 24, newcell = 25, getcell = 26, setcell = 27,
  clearcell = 28, clink_cell = 29, clink_up = 30, newclosure = 31,
  add = 32, sub = 33, mul = 34, div = 35, idiv = 36, mod = 37,
  pow = 38, band = 39, bor = 40, bxor = 41, shl = 42, shr = 43,
  unm = 44, bnot = 45, lnot = 46, len = 47, eq = 48, lt = 49,
  le = 50, concat = 51, truthy = 52, call = 53, setcallname = 54,
  tailcall = 55, ret = 56, vararg = 57, forprep = 58, fornext = 59,
  setlist = 60, tbc = 61, close_to = 62, scrub = 63,
}
M.H = H
local HELPER_COUNT = 64

local ABI = { R.rdi, R.rsi, R.rdx, R.rcx, R.r8, R.r9 }
local E = asm_mod.enc

-- Stable argument spec objects shared across chunks so the whole-call
-- encoding cache hits for recurring instruction shapes.  Data offsets are
-- program-local but still pure integers; the encoding cache only stores
-- full calls without data references (see call()).
local SLOT_SPECS, IMM_SPECS, DATA_SPECS, IMM64_SPECS = {}, {}, {}, {}
local CELLPTR_SPECS, CELLVAL_SPECS, FNPTR_SPECS = {}, {}, {}
local IMM_SPECS_N, DATA_SPECS_N, IMM64_SPECS_N = 0, 0, 0
local SPEC_CACHE_MAX = 4096
for n = 0, ir.MAX_SLOTS do
  SLOT_SPECS[n] = { k = 1, n = n, off = n * 16 }
end

local CALL_CACHE = {}
local CALL_CACHE_N = 0
local CALL_CACHE_MAX = 65536
local MAY_FAIL = {}
for opname, info in pairs(ir.OPS) do MAY_FAIL[opname] = info.fail == true end

local function ENC_ARG(reg, spec)
  local k = spec.k
  if k == 1 then return E.slot_reg(reg, spec.off)
  elseif k == 2 then return E.s_reg(reg)
  elseif k == 3 then return E.mov_r32_imm32(reg, spec.v)
  elseif k == 4 then return E.data_reg(reg, spec.off)
  elseif k == 5 then return E.cl_reg(reg)
  elseif k == 6 then return E.fr_reg(reg)
  elseif k == 7 then return E.cellsptr_reg(reg, spec.disp)
  elseif k == 8 then return E.null_reg(reg)
  elseif k == 9 or k == 10 then return E.mov_r64_imm64(reg, spec.v)
  elseif k == 11 then return E.args_reg(reg)
  elseif k == 12 then return E.out_reg(reg)
  elseif k == 13 then return E.outcap_reg(reg)
  elseif k == 14 then return E.nargs_reg(reg)
  elseif k == 15 then return E.fsize_reg(reg)
  elseif k == 16 then return E.top_reg(reg)
  elseif k == 17 then return E.rptr_reg(reg)
  elseif k == 18 then return E.cellsval_reg(reg, spec.disp)
  end
  return nil
end

local function call_fast(asm, hid, s1, s2, s3, s4, s5, s6)
  local t = CALL_CACHE[hid]
  local u
  if t then
    if s6 then
      u = t[6] and t[6][s1]
      u = u and u[s2]; u = u and u[s3]; u = u and u[s4]; u = u and u[s5]
      u = u and u[s6]
    elseif s5 then
      u = t[5] and t[5][s1]
      u = u and u[s2]; u = u and u[s3]; u = u and u[s4]; u = u and u[s5]
    elseif s4 then
      u = t[4] and t[4][s1]
      u = u and u[s2]; u = u and u[s3]; u = u and u[s4]
    elseif s3 then
      u = t[3] and t[3][s1]
      u = u and u[s2]; u = u and u[s3]
    elseif s2 then
      u = t[2] and t[2][s1]
      u = u and u[s2]
    elseif s1 then
      u = t[1] and t[1][s1]
    else
      u = t[0]
    end
    if u then
      local parts = asm.parts
      parts[#parts + 1] = u
      asm.len = asm.len + #u
      return
    end
  end
  local callb = E.call_helper(hid * 8)
  local bytes, arity, keys
  if s6 then
    bytes = ENC_ARG(ABI[1], s1) .. ENC_ARG(ABI[2], s2) .. ENC_ARG(ABI[3], s3)
      .. ENC_ARG(ABI[4], s4) .. ENC_ARG(ABI[5], s5) .. ENC_ARG(ABI[6], s6) .. callb
    arity = 6; keys = { s1, s2, s3, s4, s5, s6 }
  elseif s5 then
    bytes = ENC_ARG(ABI[1], s1) .. ENC_ARG(ABI[2], s2) .. ENC_ARG(ABI[3], s3)
      .. ENC_ARG(ABI[4], s4) .. ENC_ARG(ABI[5], s5) .. callb
    arity = 5; keys = { s1, s2, s3, s4, s5 }
  elseif s4 then
    bytes = ENC_ARG(ABI[1], s1) .. ENC_ARG(ABI[2], s2) .. ENC_ARG(ABI[3], s3)
      .. ENC_ARG(ABI[4], s4) .. callb
    arity = 4; keys = { s1, s2, s3, s4 }
  elseif s3 then
    bytes = ENC_ARG(ABI[1], s1) .. ENC_ARG(ABI[2], s2) .. ENC_ARG(ABI[3], s3) .. callb
    arity = 3; keys = { s1, s2, s3 }
  elseif s2 then
    bytes = ENC_ARG(ABI[1], s1) .. ENC_ARG(ABI[2], s2) .. callb
    arity = 2; keys = { s1, s2 }
  elseif s1 then
    bytes = ENC_ARG(ABI[1], s1) .. callb
    arity = 1; keys = { s1 }
  else
    bytes = callb; arity = 0; keys = {}
  end
  local parts = asm.parts
  parts[#parts + 1] = bytes
  asm.len = asm.len + #bytes
  if CALL_CACHE_N < CALL_CACHE_MAX then
    if not t then t = {}; CALL_CACHE[hid] = t end
    local root = t[arity]
    if not root then root = {}; t[arity] = root end
    local curn = root
    for i = 1, arity do
      local key = keys[i]
      if i == arity then
        if curn[key] == nil then curn[key] = bytes; CALL_CACHE_N = CALL_CACHE_N + 1 end
      else
        local nxt = curn[key]
        if not nxt then nxt = {}; curn[key] = nxt end
        curn = nxt
      end
    end
  end
end
local SPEC_ZERO = { k = 1 } -- placeholder; absent argument uses integer 0

-- Exact 64-bit little-endian encoding of a Lua integer literal source text.
-- Uses only doubles and floor/mod so the compiler runs on Lua 5.1-5.5.
local INT64_CACHE, INT64_CACHE_N = {}, 0
local function int64_bytes(text)
  text = tostring(text)
  local key = text
  local cached = INT64_CACHE[key]
  if cached then return cached end
  local neg = false
  if text:sub(1, 1) == "-" then neg = true; text = text:sub(2) end
  local b = { 0, 0, 0, 0, 0, 0, 0, 0 }
  if text:match("^0[xX]") then
    local digits = text:sub(3):gsub("[^0-9a-fA-F]", "")
    for i = 1, #digits do
      local carry = tonumber(digits:sub(i, i), 16)
      for j = 1, 8 do
        local v = b[j] * 16 + carry
        b[j] = v % 256
        carry = floor(v / 256)
      end
    end
  else
    local digits = text:gsub("[^0-9]", "")
    for i = 1, #digits do
      local carry = tonumber(digits:sub(i, i))
      for j = 1, 8 do
        local v = b[j] * 10 + carry
        b[j] = v % 256
        carry = floor(v / 256)
      end
    end
  end
  if neg then
    local carry = 1
    for j = 1, 8 do
      local v = (255 - b[j]) + carry
      b[j] = v % 256
      carry = floor(v / 256)
    end
  end
  local out = char(b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8])
  if INT64_CACHE_N < 4096 then
    INT64_CACHE[key] = out
    INT64_CACHE_N = INT64_CACHE_N + 1
  end
  return out
end

local DOUBLE_CACHE, DOUBLE_CACHE_N = {}, 0
local function double_bytes(v)
  local cached = DOUBLE_CACHE[v]
  if cached then return cached end
  if not string_pack then
    error("the x86-64 backend requires string.pack")
  end
  local out = string_pack("<d", v)
  if DOUBLE_CACHE_N < 4096 then
    DOUBLE_CACHE[v] = out
    DOUBLE_CACHE_N = DOUBLE_CACHE_N + 1
  end
  return out
end

local function cstring_bytes(s)
  return tostring(s) .. "\0"
end

local K_SLOT, K_S, K_IMM, K_DATA, K_CL, K_FR, K_CELLSPTR, K_NULL = 1, 2, 3, 4, 5, 6, 7, 8
local K_IMM64B, K_IMM64N, K_ARGS, K_OUT, K_OUTCAP, K_NARGS = 9, 10, 11, 12, 13, 14
local K_FSIZE, K_TOP, K_RPTR, K_CELLSVAL, K_FNPTR = 15, 16, 17, 18, 19
local SPEC_S = { k = K_S }
local SPEC_CL = { k = K_CL }
local SPEC_FR = { k = K_FR }
local SPEC_RPTR = { k = K_RPTR }
local SPEC_ARGS = { k = K_ARGS }
local SPEC_NARGS = { k = K_NARGS }
local SPEC_NULL = { k = K_NULL }

local ARITH_BIN = {
  ADD = "add", SUB = "sub", MUL = "mul", DIV = "div", IDIV = "idiv",
  MOD = "mod", POW = "pow", BAND = "band", BOR = "bor", BXOR = "bxor",
  SHL = "shl", SHR = "shr", EQ = "eq", LT = "lt", LE = "le",
  CONCAT = "concat",
}
local ARITH2 = {
  ADD = true, SUB = true, MUL = true, DIV = true, IDIV = true, MOD = true,
  POW = true, BAND = true, BOR = true, BXOR = true, SHL = true, SHR = true,
}
local ARITH_UN = { UNM = "unm", BNOT = "bnot", LEN = "len" }
local REG_KEYS = { "a", "b", "obj", "table", "key", "value", "src", "base", "cond" }

-- Origin naming for error details: exact port of the analysis in
-- backend/c/emit.lua (L-010).
local function const_str(fn, k)
  local c = fn.consts and fn.consts[k]
  return c and c.kind == "str" and c.value or nil
end

local function compute_varinfos(fn)
  local origin = {}
  local ranges_by_slot = {}
  for _, rg in ipairs(fn.local_ranges or {}) do
    local list = ranges_by_slot[rg.slot]
    if not list then list = {}; ranges_by_slot[rg.slot] = list end
    list[#list + 1] = rg
  end
  local function slot_name_at(reg, seq)
    local best
    if seq then
      local list = ranges_by_slot[reg]
      if list then
        for i = 1, #list do
          local rg = list[i]
          if rg.start_seq <= seq and seq < (rg.end_seq or math.huge) then
            if not best or rg.start_seq > best.start_seq then best = rg end
          end
        end
      end
    end
    return best and best.name or nil
  end
  local function reg_origin(reg, seq)
    local sn = slot_name_at(reg, seq)
    if sn and sn ~= "" then return sn, "local" end
    local o = origin[reg]
    if o then return o.name, o.what end
    sn = fn.slotnames and fn.slotnames[reg]
    if sn and sn ~= "" then return sn, "local" end
    return nil
  end
  local function reg_source(reg)
    local o = origin[reg]
    if o and o.src then return o.src end
    return reg
  end
  local function pick(reg, seq)
    local name, what = reg_origin(reg, seq)
    return name and { name = name, what = what, src = reg_source(reg) } or nil
  end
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
    if entry then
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
  end
  local varinfos = {}
  for _, block in ipairs(order) do
    local map = {}
    if block.opaque then
      for reg in pairs(block.opaque) do origin[reg] = nil end
    end
    for idx, instr in ipairs(block.instrs) do
      local op = instr.op
      local seq = instr.seq
      if MAY_FAIL[op] then
        if ARITH2[op] and instr.a and instr.b then
          local n1, w1 = reg_origin(instr.a, seq)
          local n2, w2 = reg_origin(instr.b, seq)
          if n1 and n2 then
            map[idx] = w1 .. " '" .. n1 .. "'\1" .. w2 .. " '" .. n2 .. "'"
          end
        end
        if not map[idx] then
          for _, key in ipairs(REG_KEYS) do
            local reg = instr[key]
            if reg then
              local name, what = reg_origin(reg, seq)
              if name then map[idx] = what .. " '" .. name .. "'"; break end
            end
          end
        end
      end
      if instr.dst then origin[instr.dst] = nil end
      if op == "LOADK" and instr.from then
        origin[instr.dst] = pick(instr.from, seq)
      elseif op == "MOVE" then
        origin[instr.dst] = pick(instr.src, seq)
      elseif op == "GETFIELD" then
        local k = const_str(fn, instr.k)
        local oname, owhat = reg_origin(instr.obj, seq)
        local what
        if oname == "_ENV" and owhat ~= "field" then what = "global"
        elseif instr.method then what = "method"
        else what = "field" end
        origin[instr.dst] = k and { name = k, what = what, recv = reg_source(instr.obj) } or nil
      elseif op == "GETTABUP" then
        local k = const_str(fn, instr.k)
        local uv = fn.upvalues and fn.upvalues[instr.index]
        origin[instr.dst] = k and { name = k, what = uv and uv.name == "_ENV" and "global" or "field" } or nil
      elseif op == "GETUPVAL" then
        local uv = fn.upvalues and fn.upvalues[instr.index]
        origin[instr.dst] = uv and uv.name and { name = uv.name, what = "upvalue" } or nil
      elseif op == "SELF" then
        local k = const_str(fn, instr.k)
        origin[instr.dst] = k and { name = k, what = "method" } or nil
        origin[instr.dst + 1] = pick(instr.obj, seq)
      elseif op == "NEWCELL" then
        origin[instr.dst] = instr.src and pick(instr.src, seq) or nil
      elseif op == "GETCELL" then
        origin[instr.dst] = pick(instr.cell, seq)
      elseif op == "SETCELL" then
        origin[instr.cell] = pick(instr.src, seq)
      elseif op == "CALL" or op == "TAILCALL" then
        local base = instr.base or 0
        local n = instr.nres
        local last = base
        if n and n > 1 then last = base + n - 1
        elseif not n or n < 0 then last = (fn.nslots or base + 1) - 1 end
        for reg = base, last do origin[reg] = nil end
      end
    end
    varinfos[block.id] = map
  end
  return varinfos
end

local Emitter = {}
Emitter.__index = Emitter

function Emitter:new(lowered, opts)
  local self = setmetatable({}, Emitter)
  self.lowered = lowered
  self.opts = opts or {}
  self.asm = A.new()
  self.fns = lowered.functions
  self.byid = {}
  for _, fn in ipairs(self.fns) do self.byid[fn.id] = fn end
  self.str_data = {}
  self.cstr_data = {}
  self.varinfo_data = {}
  self.where_data = {}
  self.source_ids = {}
  self.desc_off = {}
  self.cell_count = {}
  self.entry_mode = self.opts.entry_mode or 0
  self.entry_nup = self.opts.entry_nup or 0
  self.source_text = self.opts.source_text
  self.source_kind = self.opts.source_kind or 0
  return self
end

function Emitter:data_str(s)
  local off = self.str_data[s]
  if off then return off end
  off = self.asm:data_append(s)
  self.str_data[s] = off
  return off
end

local CSTR_CACHE, CSTR_CACHE_N = {}, 0
local function cstr_bytes(s)
  local cached = CSTR_CACHE[s]
  if cached then return cached end
  local out = cstring_bytes(s)
  if #s <= 32 and CSTR_CACHE_N < 1024 then
    CSTR_CACHE[s] = out
    CSTR_CACHE_N = CSTR_CACHE_N + 1
  end
  return out
end

function Emitter:data_cstr(s)
  local off = self.cstr_data[s]
  if off then return off end
  off = self.asm:data_append(cstr_bytes(s))
  self.cstr_data[s] = off
  return off
end

function Emitter:data_varinfo(s)
  local off = self.varinfo_data[s]
  if off then return off end
  off = self.asm:data_append(cstr_bytes(s))
  self.varinfo_data[s] = off
  return off
end

function Emitter:data_where(fn, line)
  local fw = self.where_data[fn.id]
  if not fw then fw = {}; self.where_data[fn.id] = fw end
  local off = fw[line]
  if off then return off end
  local rawsrc = fn.source or "?"
  local source = self.source_ids[rawsrc]
  if not source then
    source = diagnostics.chunkid(rawsrc)
    self.source_ids[rawsrc] = source
  end
  off = self.asm:data_append(source .. ":" .. tostring(line) .. "\0")
  fw[line] = off
  return off
end

function Emitter:build_metadata()
  local asm = self.asm
  -- Reserve the helper pointer table at data offset 0..8*64 in one piece.
  local helper_off = asm:data_align(8)
  asm:data_append(string.rep("\0", HELPER_COUNT * 8))
  assert(helper_off == 0)

  local Z8 = "\0\0\0\0\0\0\0\0"
  for _, fn in ipairs(self.fns) do
    local source_off = self:data_cstr(fn.source or "?")
    local up_ptr = 0
    local nup = fn.upvalues and #fn.upvalues or 0
    if nup > 0 then
      up_ptr = asm:data_align(8)
      asm:data_append(string.rep("\0", nup * 8))
      for i, uv in ipairs(fn.upvalues) do
        local noff = self:data_cstr(uv.name or "")
        asm:fixup(0, up_ptr + (i - 1) * 8, noff)
      end
    end
    local nslots = fn.nslots or 0
    local lstart = asm:data_align(8)
    asm:data_append(string.rep("\0", (nslots + 1) * 8))
    for i = 0, nslots - 1 do
      local noff = self:data_cstr((fn.slotnames or {})[i] or "")
      asm:fixup(0, lstart + i * 8, noff)
    end
    -- word nslots+1 remains NULL (terminator).

    -- 64-byte function descriptor: source, line, params, vararg, nslots,
    -- upname-array pointer, localname-array pointer, owner program.
    local d = asm:data_align(8)
    asm:data_append(Z8
      .. u64num(fn.line or 0)
      .. u64num(fn.params or 0)
      .. u64num(fn.is_vararg and 1 or 0)
      .. u64num(nslots)
      .. Z8 .. Z8 .. Z8
      .. u64num(fn.lastline or fn.line or 0))
    asm:fixup(0, d, source_off)
    if up_ptr ~= 0 then asm:fixup(0, d + 40, up_ptr) end
    asm:fixup(0, d + 48, lstart)
    asm:fixup(2, d + 56, 0)
    self.desc_off[fn.id] = d
  end

  -- Entry metadata: normally the wrapper's main chunk (id 0); a dumped
  -- standalone function selects its own id.
  local entry
  if self.opts.entry_id ~= nil then
    entry = self.byid[self.opts.entry_id]
  else
    entry = self.lowered.functions[1]
  end
  if not entry then error("x64 backend: unknown entry function id " .. tostring(self.opts.entry_id)) end
  self.entry_desc = self.desc_off[entry.id]
  self.entry_id = entry.id
end

function Emitter:arg_bytes(reg, spec)
  return ENC_ARG(reg, spec)
end

function Emitter:emit_arg_slow(reg, spec)
  if spec.k == K_FNPTR then
    self.asm:lea_r64_rip_label(reg, "fn:" .. spec.fn)
  else
    local b = self:arg_bytes(reg, spec)
    if not b then error("x64 arg kind " .. tostring(spec.k)) end
    self.asm:raw(b)
  end
end

function Emitter:call(hid, a, b, c, d, e, f)
  -- Patched operands (closure function pointers) or data references: no
  -- whole-call memoization, just cached per-argument encodings.
  if (a and a.k == K_FNPTR) or (b and b.k == K_FNPTR)
      or (c and c.k == K_FNPTR) or (d and d.k == K_FNPTR)
      or (e and e.k == K_FNPTR) or (f and f.k == K_FNPTR)
      or (a and a.k == K_DATA) or (b and b.k == K_DATA)
      or (c and c.k == K_DATA) or (d and d.k == K_DATA)
      or (e and e.k == K_DATA) or (f and f.k == K_DATA) then
    if a then self:emit_arg_slow(ABI[1], a) end
    if b then self:emit_arg_slow(ABI[2], b) end
    if c then self:emit_arg_slow(ABI[3], c) end
    if d then self:emit_arg_slow(ABI[4], d) end
    if e then self:emit_arg_slow(ABI[5], e) end
    if f then self:emit_arg_slow(ABI[6], f) end
    self.asm:raw(E.call_helper(hid * 8))
    return
  end
  local t = CALL_CACHE[hid]
  if t then
    if f then
      local t6 = t[6]
      local u = t6 and t6[a]
      u = u and u[b]; u = u and u[c]; u = u and u[d]; u = u and u[e]
      u = u and u[f]
      if u then self.asm:raw(u); return end
    elseif e then
      local t5 = t[5]
      local u = t5 and t5[a]
      u = u and u[b]; u = u and u[c]; u = u and u[d]; u = u and u[e]
      if u then self.asm:raw(u); return end
    elseif d then
      local t4 = t[4]
      local u = t4 and t4[a]
      u = u and u[b]; u = u and u[c]; u = u and u[d]
      if u then self.asm:raw(u); return end
    elseif c then
      local t3 = t[3]
      local u = t3 and t3[a]
      u = u and u[b]; u = u and u[c]
      if u then self.asm:raw(u); return end
    elseif b then
      local t2 = t[2]
      local u = t2 and t2[a]
      u = u and u[b]
      if u then self.asm:raw(u); return end
    elseif a then
      local t1 = t[1]
      local u = t1 and t1[a]
      if u then self.asm:raw(u); return end
    else
      local t0 = t[0]
      if t0 then self.asm:raw(t0); return end
    end
  end
  -- Assemble the bytes for this call.
  local callb = E.call_helper(hid * 8)
  local bytes, arity, keys
  if f then
    bytes = self:arg_bytes(ABI[1], a) .. self:arg_bytes(ABI[2], b)
      .. self:arg_bytes(ABI[3], c) .. self:arg_bytes(ABI[4], d)
      .. self:arg_bytes(ABI[5], e) .. self:arg_bytes(ABI[6], f) .. callb
    arity = 6; keys = { a, b, c, d, e, f }
  elseif e then
    bytes = self:arg_bytes(ABI[1], a) .. self:arg_bytes(ABI[2], b)
      .. self:arg_bytes(ABI[3], c) .. self:arg_bytes(ABI[4], d)
      .. self:arg_bytes(ABI[5], e) .. callb
    arity = 5; keys = { a, b, c, d, e }
  elseif d then
    bytes = self:arg_bytes(ABI[1], a) .. self:arg_bytes(ABI[2], b)
      .. self:arg_bytes(ABI[3], c) .. self:arg_bytes(ABI[4], d) .. callb
    arity = 4; keys = { a, b, c, d }
  elseif c then
    bytes = self:arg_bytes(ABI[1], a) .. self:arg_bytes(ABI[2], b)
      .. self:arg_bytes(ABI[3], c) .. callb
    arity = 3; keys = { a, b, c }
  elseif b then
    bytes = self:arg_bytes(ABI[1], a) .. self:arg_bytes(ABI[2], b) .. callb
    arity = 2; keys = { a, b }
  elseif a then
    bytes = self:arg_bytes(ABI[1], a) .. callb
    arity = 1; keys = { a }
  else
    bytes = callb; arity = 0; keys = {}
  end
  self.asm:raw(bytes)
  if CALL_CACHE_N < CALL_CACHE_MAX then
    if not t then t = {}; CALL_CACHE[hid] = t end
    local root = t[arity]
    if not root then
      root = {}
      t[arity] = root
    end
    local curn = root
    for i = 1, arity do
      local key = keys[i]
      if i == arity then
        if curn[key] == nil then curn[key] = bytes; CALL_CACHE_N = CALL_CACHE_N + 1 end
      else
        local nxt = curn[key]
        if not nxt then nxt = {}; curn[key] = nxt end
        curn = nxt
      end
    end
  end
end

function Emitter:slot(n)
  local t = SLOT_SPECS[n]
  if not t then t = { k = K_SLOT, n = n, off = n * 16 }; SLOT_SPECS[n] = t end
  return t
end
function Emitter:S() return SPEC_S end
function Emitter:imm(v)
  local t = IMM_SPECS[v]
  if not t then
    t = { k = K_IMM, v = v }
    if IMM_SPECS_N < SPEC_CACHE_MAX then IMM_SPECS[v] = t; IMM_SPECS_N = IMM_SPECS_N + 1 end
  end
  return t
end
function Emitter:dataoff(off)
  local t = DATA_SPECS[off]
  if not t then
    t = { k = K_DATA, off = off }
    if DATA_SPECS_N < SPEC_CACHE_MAX * 2 then DATA_SPECS[off] = t; DATA_SPECS_N = DATA_SPECS_N + 1 end
  end
  return t
end
function Emitter:imm64(kind, bytes)
  local key = kind == K_IMM64B and ("b" .. bytes) or ("n" .. bytes)
  local t = IMM64_SPECS[key]
  if not t then
    t = { k = kind, v = bytes }
    if IMM64_SPECS_N < SPEC_CACHE_MAX then IMM64_SPECS[key] = t; IMM64_SPECS_N = IMM64_SPECS_N + 1 end
  end
  return t
end
function Emitter:null() return SPEC_NULL end
function Emitter:fr() return SPEC_FR end
function Emitter:cellsptr(n)
  local disp = self:cells_disp(n)
  local t = CELLPTR_SPECS[disp]
  if not t then t = { k = K_CELLSPTR, disp = disp }; CELLPTR_SPECS[disp] = t end
  return t
end
function Emitter:rptr() return SPEC_RPTR end
function Emitter:cl() return SPEC_CL end
function Emitter:argsr() return SPEC_ARGS end
function Emitter:nargsr() return SPEC_NARGS end

function Emitter:cells_disp(slot)
  local C = (self.cell_count[self.cur_fn.id] or math.max(self.cur_fn.nslots or 0, 1)) * 8
  return -(200 + C) + 8 * slot
end

function Emitter:emit_setwhere(fn, instr)
  if not instr.line or instr.line == self.lastline then return end
  self.lastline = instr.line
  self.varinfo_clean = true
  local off = self:data_where(fn, instr.line)
  self:call(H.setwhere, SPEC_S, self:dataoff(off), self:imm(instr.line))
end

function Emitter:emit_varinfo_map(map, idx, op)
  local m = map[idx]
  if m then
    local off = self:data_varinfo(m)
    self:call(H.varinfo, SPEC_S, self:dataoff(off))
    self.varinfo_clean = false
  elseif MAY_FAIL[op] then
    if not self.varinfo_clean then
      self:call(H.varinfo, SPEC_S, SPEC_NULL)
    end
  end
end

local PRO_BASE, PRO_BASE_N = {}, 0
local PRO_TAIL, PRO_TAIL_N = {}, 0
local B_PUSH_RBP = "\x55"
local B_MOV_RBP_RSP = "\x48\x89\xE5"
local B_LEAVE = "\xC9"
local B_RET = "\xC3"

-- Per-opcode emission handlers.  A dispatch table replaces a long
-- if/elseif chain on opcode strings (a large win for the native compiler
-- itself, where every comparison and method call is a runtime helper).
local HANDLERS = {}

local function h_move(self, fn, instr, a)
  call_fast(a, H.move, SLOT_SPECS[instr.dst], SLOT_SPECS[instr.src])
end
HANDLERS.MOVE = h_move

local function h_loadk(self, fn, instr, a)
  local c = fn.consts[instr.k]
  local kind = c.kind
  if kind == "nil" then
    call_fast(a, H.loadnil, SLOT_SPECS[instr.dst])
  elseif kind == "bool" then
    call_fast(a, H.loadbool, SLOT_SPECS[instr.dst], self:imm(c.value and 1 or 0))
  elseif kind == "int" then
    call_fast(a, H.loadint, SLOT_SPECS[instr.dst], self:imm64(K_IMM64B, int64_bytes(c.text)))
  elseif kind == "num" then
    call_fast(a, H.loadnumbits, SLOT_SPECS[instr.dst], self:imm64(K_IMM64B, double_bytes(c.value)))
  elseif kind == "str" then
    local off = self:data_str(c.value)
    self:call(H.loadstr, SPEC_S, SLOT_SPECS[instr.dst], self:dataoff(off), self:imm(#c.value))
  else
    error("x64 backend: unknown constant kind " .. tostring(kind))
  end
end
HANDLERS.LOADK = h_loadk

local function h_loadnil(self, fn, instr, a)
  call_fast(a, H.loadnil, SLOT_SPECS[instr.dst])
end
HANDLERS.LOADNIL = h_loadnil

local function h_newtable(self, fn, instr, a)
  call_fast(a, H.newtable, SPEC_S, SLOT_SPECS[instr.dst])
end
HANDLERS.NEWTABLE = h_newtable

local function h_gettable(self, fn, instr, a)
  call_fast(a, H.gettable, SPEC_S, SLOT_SPECS[instr.dst], SLOT_SPECS[instr.obj], SLOT_SPECS[instr.key])
end
HANDLERS.GETTABLE = h_gettable

local function h_settable(self, fn, instr, a)
  call_fast(a, H.settable, SPEC_S, SLOT_SPECS[instr.table], SLOT_SPECS[instr.key], SLOT_SPECS[instr.value])
end
HANDLERS.SETTABLE = h_settable

local function h_getfield(self, fn, instr, a)
  local c = fn.consts[instr.k]
  local off = self:data_str(c.value)
  self:call(H.getfield, SPEC_S, SLOT_SPECS[instr.dst], SLOT_SPECS[instr.obj],
    self:dataoff(off), self:imm(#c.value))
end
HANDLERS.GETFIELD = h_getfield

local function h_setfield(self, fn, instr, a)
  local c = fn.consts[instr.k]
  local off = self:data_str(c.value)
  self:call(H.setfield, SPEC_S, SLOT_SPECS[instr.obj], self:dataoff(off),
    self:imm(#c.value), SLOT_SPECS[instr.src])
end
HANDLERS.SETFIELD = h_setfield

local function h_getupval(self, fn, instr, a)
  call_fast(a, H.getupval, SPEC_CL, SLOT_SPECS[instr.dst], self:imm(instr.index - 1))
end
HANDLERS.GETUPVAL = h_getupval

local function h_setupval(self, fn, instr, a)
  call_fast(a, H.setupval, SPEC_CL, self:imm(instr.index - 1), SLOT_SPECS[instr.src])
end
HANDLERS.SETUPVAL = h_setupval

local function h_newcell(self, fn, instr, a)
  local src = instr.src and SLOT_SPECS[instr.src] or SPEC_NULL
  call_fast(a, H.newcell, SPEC_S, self:cellsptr(instr.dst), src)
end
HANDLERS.NEWCELL = h_newcell

local function h_getcell(self, fn, instr, a)
  call_fast(a, H.getcell, SLOT_SPECS[instr.dst], self:cellsptr(instr.cell))
end
HANDLERS.GETCELL = h_getcell

local function h_setcell(self, fn, instr, a)
  call_fast(a, H.setcell, self:cellsptr(instr.cell), SLOT_SPECS[instr.src])
end
HANDLERS.SETCELL = h_setcell

local function h_closure(self, fn, instr, a)
  local target = self.byid[instr.fid]
  local nup = target and #target.upvalues or 0
  self:call(H.newclosure, SPEC_S, SLOT_SPECS[instr.dst],
    { k = K_FNPTR, fn = instr.fid }, self:imm(nup), self:dataoff(self.desc_off[instr.fid]))
  if target then
    for i, uv in ipairs(target.upvalues) do
      if uv.from_local ~= nil then
        call_fast(a, H.clink_cell, SLOT_SPECS[instr.dst], self:imm(i - 1), self:cellsptr(uv.from_local))
      else
        call_fast(a, H.clink_up, SLOT_SPECS[instr.dst], self:imm(i - 1), SPEC_CL,
          self:imm((uv.from_upvalue or 1) - 1))
      end
    end
  end
end
HANDLERS.CLOSURE = h_closure

for opname, hname in pairs(ARITH_BIN) do
  local hid = H[hname]
  HANDLERS[opname] = function(self, fn, instr, a)
    call_fast(a, hid, SPEC_S, SLOT_SPECS[instr.dst], SLOT_SPECS[instr.a], SLOT_SPECS[instr.b])
  end
end
for opname, hname in pairs(ARITH_UN) do
  local hid = H[hname]
  HANDLERS[opname] = function(self, fn, instr, a)
    call_fast(a, hid, SPEC_S, SLOT_SPECS[instr.dst], SLOT_SPECS[instr.a])
  end
end

local function h_lnot(self, fn, instr, a)
  call_fast(a, H.lnot, SLOT_SPECS[instr.dst], SLOT_SPECS[instr.a])
end
HANDLERS.NOT = h_lnot

local function h_jmp(self, fn, instr, a)
  if instr.close_to then
    self:emit_setwhere(fn, instr)
    call_fast(a, H.close_to, SPEC_S, SPEC_FR, self:imm(instr.close_to))
  end
  call_fast(a, H.hook_count, SPEC_S)
  a:jmp("b:" .. fn.id .. ":" .. instr.target.id)
end
HANDLERS.JMP = h_jmp

local function h_jmpif(self, fn, instr, a)
  call_fast(a, H.hook_count, SPEC_S)
  call_fast(a, H.truthy, SLOT_SPECS[instr.cond])
  a:raw("\x85\xC0")
  a:jcc(A.CC.jne, "b:" .. fn.id .. ":" .. instr.target.id)
end
HANDLERS.JMPIF = h_jmpif

local function h_jmpifnot(self, fn, instr, a)
  call_fast(a, H.hook_count, SPEC_S)
  call_fast(a, H.truthy, SLOT_SPECS[instr.cond])
  a:raw("\x85\xC0")
  a:jcc(A.CC.je, "b:" .. fn.id .. ":" .. instr.target.id)
end
HANDLERS.JMPIFNOT = h_jmpifnot

local function h_call(self, fn, instr, a)
  if instr.callname then
    local noff = self:data_cstr(instr.callname)
    local woff = self:data_cstr(instr.callwhat or "")
    self:call(H.setcallname, SPEC_S, self:dataoff(noff), self:dataoff(woff), self:imm(0))
  end
  a:raw(E.s_reg(R.rdi))
  self:emit_arg_slow(R.rsi, SLOT_SPECS[instr.base])
  if instr.nargs and instr.nargs >= 0 then
    a:raw(E.mov_r32_imm32(R.rdx, instr.nargs))
  else
    a:raw(E.top_reg(R.rax))
    a:raw(E.sub_r32_imm(R.rax, instr.base + 1))
    a:raw(E.mov_r32_r(R.rdx, R.rax))
  end
  a:raw(E.mov_r32_imm32(R.rcx, instr.nres))
  a:raw(E.call_helper(H.call * 8))
  if instr.nres == -1 then
    a:raw(E.add_r32_imm(R.rax, instr.base))
    a:raw(E.mov_m32_r(R.rbp, -72, R.rax))
  end
end
HANDLERS.CALL = h_call

local function h_tailcall(self, fn, instr, a, epilogue)
  if instr.callname then
    local noff = self:data_cstr(instr.callname)
    local woff = self:data_cstr(instr.callwhat or "")
    self:call(H.setcallname, SPEC_S, self:dataoff(noff), self:dataoff(woff), self:imm(1))
  end
  a:raw(E.s_reg(R.rdi))
  a:raw(E.fr_reg(R.rsi))
  self:emit_arg_slow(R.rdx, SLOT_SPECS[instr.base])
  if instr.nargs and instr.nargs >= 0 then
    a:raw(E.mov_r32_imm32(R.rcx, instr.nargs))
  else
    a:raw(E.top_reg(R.rax))
    a:raw(E.sub_r32_imm(R.rax, instr.base + 1))
    a:raw(E.mov_r32_r(R.rcx, R.rax))
  end
  a:raw(E.call_helper(H.tailcall * 8))
  a:raw(E.mov_r32_imm32(R.rax, 4294967295))
  a:jmp(epilogue)
end
HANDLERS.TAILCALL = h_tailcall

local function h_return(self, fn, instr, a, epilogue)
  a:raw(E.s_reg(R.rdi))
  a:raw(E.fr_reg(R.rsi))
  a:raw(E.out_reg(R.rdx))
  a:raw(E.outcap_reg(R.rcx))
  self:emit_arg_slow(R.r8, SLOT_SPECS[instr.base])
  if instr.n >= 0 then
    a:raw(E.mov_r32_imm32(R.r9, instr.n))
  else
    a:raw(E.top_reg(R.rax))
    a:raw(E.sub_r32_imm(R.rax, instr.base))
    a:raw(E.mov_r32_r(R.r9, R.rax))
  end
  a:raw(E.call_helper(H.ret * 8))
  a:jmp(epilogue)
end
HANDLERS.RETURN = h_return

local function h_vararg(self, fn, instr, a)
  self:emit_arg_slow(R.rdi, SPEC_ARGS)
  self:emit_arg_slow(R.rsi, SPEC_NARGS)
  a:raw(E.mov_r32_imm32(R.rdx, fn.params or 0))
  self:emit_arg_slow(R.rcx, SLOT_SPECS[instr.dst])
  a:raw(E.mov_r32_imm32(R.r8, instr.n))
  a:raw(E.fsize_reg(R.r9))
  if instr.dst ~= 0 then a:raw(E.sub_r32_imm(R.r9, instr.dst)) end
  a:raw(E.call_helper(H.vararg * 8))
  if instr.n == -1 then
    if instr.dst ~= 0 then a:raw(E.add_r32_imm(R.rax, instr.dst)) end
    a:raw(E.mov_m32_r(R.rbp, -72, R.rax))
  end
end
HANDLERS.VARARG = h_vararg

local function h_forprep(self, fn, instr, a)
  call_fast(a, H.forprep, SPEC_S, SLOT_SPECS[instr.base])
  a:raw("\x85\xC0")
  a:jcc(A.CC.je, "b:" .. fn.id .. ":" .. instr.target.id)
end
HANDLERS.FORPREP = h_forprep

local function h_forloop(self, fn, instr, a)
  call_fast(a, H.hook_count, SPEC_S)
  call_fast(a, H.fornext, SPEC_S, SLOT_SPECS[instr.base])
  a:raw("\x85\xC0")
  a:jcc(A.CC.jne, "b:" .. fn.id .. ":" .. instr.target.id)
end
HANDLERS.FORLOOP = h_forloop

local function h_setlist(self, fn, instr, a)
  self:emit_arg_slow(R.rdi, SPEC_S)
  self:emit_arg_slow(R.rsi, SLOT_SPECS[instr.table])
  a:raw(E.mov_r32_imm32(R.rdx, instr.start))
  self:emit_arg_slow(R.rcx, SLOT_SPECS[instr.base])
  if instr.count >= 0 then
    a:raw(E.mov_r32_imm32(R.r8, instr.count))
  else
    a:raw(E.top_reg(R.rax))
    a:raw(E.sub_r32_imm(R.rax, instr.base))
    a:raw(E.mov_r32_r(R.r8, R.rax))
  end
  a:raw(E.call_helper(H.setlist * 8))
end
HANDLERS.SETLIST = h_setlist

local function h_tbc(self, fn, instr, a)
  call_fast(a, H.tbc, SPEC_S, SPEC_FR, self:imm(instr.slot),
    self:imm((instr.iscell == 1 or instr.iscell == true) and 1 or 0))
end
HANDLERS.TBC = h_tbc

local function h_close(self, fn, instr, a)
  call_fast(a, H.close_to, SPEC_S, SPEC_FR, self:imm(instr.level))
end
HANDLERS.CLOSE = h_close

local function h_scrub(self, fn, instr, a)
  call_fast(a, H.scrub, SPEC_RPTR, self:imm(instr.base), self:imm(instr.count))
end
HANDLERS.SCRUB = h_scrub

local function h_scrubcell(self, fn, instr, a)
  call_fast(a, H.clearcell, self:cellsptr(instr.slot))
end
HANDLERS.SCRUBCELL = h_scrubcell

function Emitter:emit_function(fn)
  local asm = self.asm
  local a = asm
  local timed = prof.enabled()
  local t0 = timed and os.clock() or nil
  self.cur_fn = fn
  local nslots = fn.nslots or 0
  local framesize = nslots
  local C = math.max(nslots, 1) * 8
  self.cell_count[fn.id] = math.max(nslots, 1)
  local save12 = -(200 + C + 16)
  local save13 = -(200 + C + 8)
  local used = 200 + C + 16
  local frame_size = math.ceil(used / 16) * 16
  self.frame_size = frame_size

  -- Fixed local offsets from rbp:
  --   -8 S, -16 cl, -24 args, -32 nargs, -40 out, -48 outcap,
  --   -56 rptr, -64 fsize, -72 top; fr at -200..-73; cells below;
  --   saved r12/r13 below the cell array.
  --   r12 = data base, r13 = register window r (callee-saved).
  a:label("fn:" .. fn.id)
  local base = PRO_BASE[C]
  if not base then
    base = B_PUSH_RBP .. B_MOV_RBP_RSP .. E.sub_rsp(frame_size)
      .. E.mov_m64_r(R.rbp, save12, R.r12)
      .. E.mov_m64_r(R.rbp, save13, R.r13)
      .. E.mov_m64_r(R.rbp, -8, R.rdi)
      .. E.mov_m64_r(R.rbp, -16, R.rsi)
      .. E.mov_m64_r(R.rbp, -24, R.rdx)
      .. E.mov_m32_r(R.rbp, -32, R.rcx)
      .. E.mov_m64_r(R.rbp, -40, R.r8)
      .. E.mov_m32_r(R.rbp, -48, R.r9)
    if PRO_BASE_N < 512 then PRO_BASE[C] = base; PRO_BASE_N = PRO_BASE_N + 1 end
  end
  a:raw(base)
  a:lea_r64_rip_data(R.r12, 0)
  local params = fn.params or 0
  local has_cells = fn.has_cells and 1 or 0
  local isvar = fn.is_vararg and 1 or 0
  local env_code = 0
  if fn.env_slot then
    env_code = (self.opts.env_upvalue and 1000 or 2000) + fn.env_slot
  end
  local shape = ((((params * 4096 + framesize) * 4 + has_cells * 2 + isvar) * 4096) + env_code)
  local tail = PRO_TAIL[shape]
  if not tail then
    local t = {}
    local function add(x) t[#t + 1] = x end
    if fn.is_vararg then
      add(E.nargs_reg(R.rax))
      if params ~= 0 then add(E.sub_r32_imm(R.rax, params)) end
      add(E.xor_r32(R.rcx))
      add("\x85\xC0")
      add("\x0F\x48\xC1") -- cmovs eax, ecx (clamp extra args to zero)
      if framesize ~= 0 then add(E.add_r32_imm(R.rax, framesize)) end
      add(E.mov_m32_r(R.rbp, -64, R.rax))
    else
      add(E.mov_m32_imm(R.rbp, -64, framesize))
    end
    add(E.s_reg(R.rdi))
    if fn.is_vararg then add(E.fsize_reg(R.rsi)) else add(E.mov_r32_imm32(R.rsi, framesize)) end
    add(E.call_helper(H.stack_alloc * 8))
    add(E.mov_m64_r(R.rbp, -56, R.rax))
    add(E.mov_r64_r(R.r13, R.rax))
    if fn.has_cells then
      add(E.lea_base_disp(R.rdi, R.rbp, -(200 + C)))
      add(E.mov_r32_imm32(R.rsi, framesize > 0 and framesize or 1))
      add(E.call_helper(H.zerocells * 8))
    end
    add(E.rptr_reg(R.rdi))
    if fn.is_vararg then add(E.fsize_reg(R.rsi)) else add(E.mov_r32_imm32(R.rsi, framesize)) end
    add(E.call_helper(H.initregs * 8))
    add(E.rptr_reg(R.rdi))
    add(E.mov_r32_imm32(R.rsi, params))
    add(E.args_reg(R.rdx))
    add(E.nargs_reg(R.rcx))
    add(E.call_helper(H.setparams * 8))
    add(E.s_reg(R.rdi))
    add(E.fr_reg(R.rsi))
    add(E.rptr_reg(R.rdx))
    if fn.is_vararg then add(E.fsize_reg(R.rcx)) else add(E.mov_r32_imm32(R.rcx, framesize)) end
    if fn.has_cells then
      add(E.lea_base_disp(R.r8, R.rbp, -(200 + C)))
      add(E.mov_r32_imm32(R.r9, framesize > 0 and framesize or 1))
    else
      add(E.xor_r32(R.r8))
      add(E.xor_r32(R.r9))
    end
    add(E.call_helper(H.pushframe * 8))
    add(E.fr_reg(R.rdi))
    add(E.cl_reg(R.rsi))
    add(E.call_helper(H.setframecl * 8))
    if fn.env_slot then
      if self.opts.env_upvalue then
        add(E.cl_reg(R.rdi))
        add(E.slot_reg(R.rsi, fn.env_slot * 16))
        add(E.mov_r32_imm32(R.rdx, 0))
        add(E.call_helper(H.getupval * 8))
      else
        add(E.s_reg(R.rdi))
        add(E.slot_reg(R.rsi, fn.env_slot * 16))
        add(E.call_helper(H.setenv * 8))
      end
    end
    add(E.s_reg(R.rdi))
    add(E.call_helper(H.entry_hook * 8))
    add(E.mov_m32_imm(R.rbp, -72, 0))
    tail = table.concat(t)
    if PRO_TAIL_N < 4096 then PRO_TAIL[shape] = tail; PRO_TAIL_N = PRO_TAIL_N + 1 end
  end
  a:raw(tail)

  if t0 then prof.record("fast:x64prologue", os.clock() - t0); t0 = os.clock() end
  self.lastline = nil
  local varinfos
  do
    local any_fail = false
    for _, block in ipairs(fn.blocks) do
      for _, instr in ipairs(block.instrs) do
        if MAY_FAIL[instr.op] then any_fail = true; break end
      end
      if any_fail then break end
    end
    varinfos = any_fail and compute_varinfos(fn) or {}
  end
  if t0 then prof.record("fast:x64varinfo", os.clock() - t0); t0 = os.clock() end
  local epilogue = "ep:" .. fn.id

  for _, block in ipairs(fn.blocks) do
    a:label("b:" .. fn.id .. ":" .. block.id)
    self.varinfo_clean = false
    local vmap = varinfos[block.id] or {}
    for idx, instr in ipairs(block.instrs) do
      local op = instr.op
      if instr.line and instr.line ~= self.lastline then
        self:emit_setwhere(fn, instr)
      end
      local m = vmap[idx]
      if m then
        local moff = self:data_varinfo(m)
        self:call(H.varinfo, SPEC_S, self:dataoff(moff))
        self.varinfo_clean = false
      elseif MAY_FAIL[op] and not self.varinfo_clean then
        call_fast(a, H.varinfo, SPEC_S, SPEC_NULL)
      end
      local handler = HANDLERS[op]
      if not handler then
        error("x64 backend: unhandled IR opcode " .. tostring(op))
      end
      handler(self, fn, instr, a, epilogue)
    end
    if block.next and block.next.id ~= block.id + 1 then
      call_fast(a, H.hook_count, SPEC_S)
      a:jmp("b:" .. fn.id .. ":" .. block.next.id)
    end
  end

  if t0 then prof.record("fast:x64body", os.clock() - t0); t0 = os.clock() end
  -- Fallthrough: pop the frame and return zero results.
  call_fast(a, H.popframe, SPEC_S, SPEC_FR)
  a:mov_r32_imm32(R.rax, 0)
  a:label(epilogue)
  a:raw(E.mov_r64_m(R.r12, R.rbp, save12) .. E.mov_r64_m(R.r13, R.rbp, save13)
    .. B_LEAVE .. B_RET)
  if t0 then prof.record("fast:x64tail", os.clock() - t0) end
end

function Emitter:run()
  local timed = prof.enabled()
  local t0 = timed and os.clock() or nil
  self:build_metadata()
  if timed then prof.record("fast:x64meta", os.clock() - t0); t0 = os.clock() end
  for _, fn in ipairs(self.fns) do
    self:emit_function(fn)
  end
  if timed then prof.record("fast:x64funcs", os.clock() - t0); t0 = os.clock() end
  local asm = self.asm
  local entry_code = asm.labels["fn:" .. self.entry_id]
  -- Function table and source metadata for string.dump: entries are
  -- { code_off, desc_off, local_id, reserved } (16 bytes each).
  local ftab_off = asm:data_align(8)
  for _, fn in ipairs(self.fns) do
    local co = asm.labels["fn:" .. fn.id] or 0
    local doff = self.desc_off[fn.id] or 0
    asm:data_append(asm_mod.u32(co) .. asm_mod.u32(doff)
      .. asm_mod.u32(fn.id) .. asm_mod.u32(0))
  end
  local source_off, source_len = 0, 0
  if self.source_text then
    source_off = asm:data_append(self.source_text)
    source_len = #self.source_text
  end
  local code, data, data_start = asm:finalize()
  -- Build the blob.
  local nfixups = #(asm._fixups or {})
  local header = "LNCJIT1\0"
    .. asm_mod.u32(3)
    .. asm_mod.u32(#code)
    .. asm_mod.u32(#data)
    .. asm_mod.u32(nfixups)
    .. asm_mod.u32(HELPER_COUNT)
    .. asm_mod.u32(entry_code or 0)
    .. asm_mod.u32(self.entry_desc or 0)
    .. asm_mod.u32(self.entry_mode)
    .. asm_mod.u32(self.entry_nup)
    .. asm_mod.u32(#self.fns)
    .. asm_mod.u32(ftab_off)
    .. asm_mod.u32(source_off)
    .. asm_mod.u32(source_len)
    .. asm_mod.u32(self.source_kind)
  assert(#header == 64)
  if timed then prof.record("fast:x64finalize", os.clock() - t0); t0 = os.clock() end
  local fx = {}
  for _, f in ipairs(asm._fixups or {}) do
    fx[#fx + 1] = asm_mod.u32(f.kind) .. asm_mod.u32(f.off) .. u64num(f.arg)
  end
  local out = header .. code .. data .. table.concat(fx)
  if timed then prof.record("fast:x64blob", os.clock() - t0) end
  return out
end

function M.emit(lowered, opts)
  local e = Emitter:new(lowered, opts)
  return e:run()
end

return M
