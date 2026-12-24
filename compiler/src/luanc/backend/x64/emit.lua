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

local function u64num(v)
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
      if ir.may_fail(op) then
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
  self.slot_specs = {}
  self.imm_specs = {}
  self.data_specs = {}
  self.cell_specs = {}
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

function Emitter:data_cstr(s)
  local off = self.cstr_data[s]
  if off then return off end
  off = self.asm:data_append(cstring_bytes(s))
  self.cstr_data[s] = off
  return off
end

function Emitter:data_varinfo(s)
  local off = self.varinfo_data[s]
  if off then return off end
  off = self.asm:data_append(cstring_bytes(s))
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

  local function z8() return "\0\0\0\0\0\0\0\0" end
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
    asm:data_append(z8()
      .. u64num(fn.line or 0)
      .. u64num(fn.params or 0)
      .. u64num(fn.is_vararg and 1 or 0)
      .. u64num(nslots)
      .. z8() .. z8() .. z8())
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

function Emitter:emit_arg(reg, spec)
  local a = self.asm
  local k = spec.k
  if k == K_SLOT then
    a:mov_r64_m(reg, R.rbp, -56)
    local off = spec.off
    if off ~= 0 then a:add_r64_imm(reg, off) end
  elseif k == K_S then a:mov_r64_m(reg, R.rbp, -8)
  elseif k == K_IMM then a:mov_r32_imm32(reg, spec.v)
  elseif k == K_DATA then a:lea_r64_rip_data(reg, spec.off)
  elseif k == K_CL then a:mov_r64_m(reg, R.rbp, -16)
  elseif k == K_FR then a:lea_r64_ebp(reg, -200)
  elseif k == K_CELLSPTR then a:lea_r64_ebp(reg, self:cells_disp(spec.n))
  elseif k == K_NULL then a:mov_r32_imm32(reg, 0)
  elseif k == K_IMM64B or k == K_IMM64N then a:mov_r64_imm64(reg, spec.v)
  elseif k == K_FNPTR then a:lea_r64_rip_label(reg, "fn:" .. spec.fn)
  elseif k == K_ARGS then a:mov_r64_m(reg, R.rbp, -24)
  elseif k == K_OUT then a:mov_r64_m(reg, R.rbp, -40)
  elseif k == K_OUTCAP then a:mov_r32_m(reg, R.rbp, -48)
  elseif k == K_NARGS then a:mov_r32_m(reg, R.rbp, -32)
  elseif k == K_FSIZE then a:mov_r32_m(reg, R.rbp, -64)
  elseif k == K_TOP then a:mov_r32_m(reg, R.rbp, -72)
  elseif k == K_RPTR then a:mov_r64_m(reg, R.rbp, -56)
  elseif k == K_CELLSVAL then a:mov_r64_m(reg, R.rbp, self:cells_disp(spec.n))
  else error("x64 arg kind " .. tostring(k)) end
end

function Emitter:call(hid, a, b, c, d, e, f)
  if a then self:emit_arg(ABI[1], a) end
  if b then self:emit_arg(ABI[2], b) end
  if c then self:emit_arg(ABI[3], c) end
  if d then self:emit_arg(ABI[4], d) end
  if e then self:emit_arg(ABI[5], e) end
  if f then self:emit_arg(ABI[6], f) end
  self.asm:call_helper(hid * 8)
end

function Emitter:slot(n)
  local t = self.slot_specs[n]
  if not t then t = { k = K_SLOT, n = n, off = n * 16 }; self.slot_specs[n] = t end
  return t
end
function Emitter:S() return SPEC_S end
function Emitter:imm(v)
  local t = self.imm_specs[v]
  if not t then t = { k = K_IMM, v = v }; self.imm_specs[v] = t end
  return t
end
function Emitter:dataoff(off)
  local t = self.data_specs[off]
  if not t then t = { k = K_DATA, off = off }; self.data_specs[off] = t end
  return t
end
function Emitter:null() return SPEC_NULL end
function Emitter:fr() return SPEC_FR end
function Emitter:cellsptr(n)
  local t = self.cell_specs[n]
  if not t then t = { k = K_CELLSPTR, n = n }; self.cell_specs[n] = t end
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
  local off = self:data_where(fn, instr.line)
  self:call(H.setwhere, self:S(), self:dataoff(off), self:imm(instr.line))
end

function Emitter:emit_varinfo_map(map, idx, op)
  if map[idx] then
    local off = self:data_varinfo(map[idx])
    self:call(H.varinfo, self:S(), self:dataoff(off))
  elseif ir.may_fail(op) then
    self:call(H.varinfo, self:S(), self:null())
  end
end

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
  local used = 200 + C
  local frame_size = math.ceil(used / 16) * 16
  self.frame_size = frame_size

  -- Fixed local offsets from rbp:
  --   -8 S, -16 cl, -24 args, -32 nargs, -40 out, -48 outcap,
  --   -56 rptr, -64 fsize, -72 top; fr at -200..-73; cells below.
  a:label("fn:" .. fn.id)
  a:push_rbp()
  a:mov_rbp_rsp()
  a:sub_rsp_imm(frame_size)
  a:mov_m64_r(R.rbp, -8, R.rdi)
  a:mov_m64_r(R.rbp, -16, R.rsi)
  a:mov_m64_r(R.rbp, -24, R.rdx)
  a:mov_m32_r(R.rbp, -32, R.rcx)
  a:mov_m64_r(R.rbp, -40, R.r8)
  a:mov_m32_r(R.rbp, -48, R.r9)

  -- fsize_
  if fn.is_vararg then
    a:mov_r32_m(R.rax, R.rbp, -32)
    if (fn.params or 0) ~= 0 then a:sub_r32_imm(R.rax, fn.params or 0) end
    a:test_r32_r(R.rax, R.rax)
    local ok = "fsok_" .. fn.id
    a:jcc(A.CC.jns, ok)
    a:xor_r32_r(R.rax, R.rax)
    a:label(ok)
    if framesize ~= 0 then a:add_r32_imm(R.rax, framesize) end
    a:mov_m32_r(R.rbp, -64, R.rax)
  else
    a:mov_m32_imm(R.rbp, -64, framesize)
  end

  -- r = lnc_stack_alloc(S, fsize_)
  a:mov_r64_m(R.rdi, R.rbp, -8)
  if fn.is_vararg then a:mov_r32_m(R.rsi, R.rbp, -64)
  else a:mov_r32_imm32(R.rsi, framesize) end
  a:call_helper(H.stack_alloc * 8)
  a:mov_m64_r(R.rbp, -56, R.rax)

  -- zero cells
  if fn.has_cells then
    a:lea_r64_ebp(R.rdi, -(200 + C))
    a:mov_r32_imm32(R.rsi, math.max(framesize, 1))
    a:call_helper(H.zerocells * 8)
  end

  -- initregs(r, fsize)
  a:mov_r64_m(R.rdi, R.rbp, -56)
  if fn.is_vararg then a:mov_r32_m(R.rsi, R.rbp, -64)
  else a:mov_r32_imm32(R.rsi, framesize) end
  a:call_helper(H.initregs * 8)

  -- setparams(r, params, args, nargs)
  a:mov_r64_m(R.rdi, R.rbp, -56)
  a:mov_r32_imm32(R.rsi, fn.params or 0)
  a:mov_r64_m(R.rdx, R.rbp, -24)
  a:mov_r32_m(R.rcx, R.rbp, -32)
  a:call_helper(H.setparams * 8)

  -- pushframe(S, &fr, r, n, cells, ncells)
  a:mov_r64_m(R.rdi, R.rbp, -8)
  a:lea_r64_ebp(R.rsi, -200)
  a:mov_r64_m(R.rdx, R.rbp, -56)
  if fn.is_vararg then a:mov_r32_m(R.rcx, R.rbp, -64)
  else a:mov_r32_imm32(R.rcx, framesize) end
  if fn.has_cells then
    a:lea_r64_ebp(R.r8, -(200 + C))
    a:mov_r32_imm32(R.r9, math.max(framesize, 1))
  else
    a:xor_r32_r(R.r8, R.r8)
    a:xor_r32_r(R.r9, R.r9)
  end
  a:call_helper(H.pushframe * 8)

  -- fr.cl = cl
  a:lea_r64_ebp(R.rdi, -200)
  a:mov_r64_m(R.rsi, R.rbp, -16)
  a:call_helper(H.setframecl * 8)

  if fn.env_slot then
    if self.opts.env_upvalue then
      -- Main chunk of a raw load(): _ENV is the first closure upvalue
      -- (initialized by the loader to the requested environment).
      self:call(H.getupval, self:cl(), self:slot(fn.env_slot), self:imm(0))
    else
      a:mov_r64_m(R.rdi, R.rbp, -8)
      self:emit_arg(R.rsi, self:slot(fn.env_slot))
      a:call_helper(H.setenv * 8)
    end
  end
  a:mov_r64_m(R.rdi, R.rbp, -8)
  a:call_helper(H.entry_hook * 8)
  a:mov_m32_imm(R.rbp, -72, 0)

  if t0 then prof.record("fast:x64prologue", os.clock() - t0); t0 = os.clock() end
  self.lastline = nil
  local varinfos = compute_varinfos(fn)
  if t0 then prof.record("fast:x64varinfo", os.clock() - t0); t0 = os.clock() end
  local epilogue = "ep:" .. fn.id

  for _, block in ipairs(fn.blocks) do
    a:label("b:" .. fn.id .. ":" .. block.id)
    local vmap = varinfos[block.id] or {}
    for idx, instr in ipairs(block.instrs) do
      local op = instr.op
      self:emit_setwhere(fn, instr)
      self:emit_varinfo_map(vmap, idx, op)

      if op == "MOVE" then
        self:call(H.move, self:slot(instr.dst), self:slot(instr.src))
      elseif op == "LOADK" then
        local c = fn.consts[instr.k]
        if c.kind == "nil" then
          self:call(H.loadnil, self:slot(instr.dst))
        elseif c.kind == "bool" then
          self:call(H.loadbool, self:slot(instr.dst), self:imm(c.value and 1 or 0))
        elseif c.kind == "int" then
          self:call(H.loadint, self:slot(instr.dst), { k = K_IMM64B, v = int64_bytes(c.text) })
        elseif c.kind == "num" then
          self:call(H.loadnumbits, self:slot(instr.dst), { k = K_IMM64B, v = double_bytes(c.value) })
        elseif c.kind == "str" then
          local off = self:data_str(c.value)
          self:call(H.loadstr, self:S(), self:slot(instr.dst), self:dataoff(off), self:imm(#c.value))
        else
          error("x64 backend: unknown constant kind " .. tostring(c.kind))
        end
      elseif op == "LOADNIL" then
        self:call(H.loadnil, self:slot(instr.dst))
      elseif op == "NEWTABLE" then
        self:call(H.newtable, self:S(), self:slot(instr.dst))
      elseif op == "GETTABLE" then
        self:call(H.gettable, self:S(), self:slot(instr.dst), self:slot(instr.obj), self:slot(instr.key))
      elseif op == "SETTABLE" then
        self:call(H.settable, self:S(), self:slot(instr.table), self:slot(instr.key), self:slot(instr.value))
      elseif op == "GETFIELD" then
        local c = fn.consts[instr.k]
        local off = self:data_str(c.value)
        self:call(H.getfield, self:S(), self:slot(instr.dst), self:slot(instr.obj), self:dataoff(off), self:imm(#c.value))
      elseif op == "SETFIELD" then
        local c = fn.consts[instr.k]
        local off = self:data_str(c.value)
        self:call(H.setfield, self:S(), self:slot(instr.obj), self:dataoff(off), self:imm(#c.value), self:slot(instr.src))
      elseif op == "GETUPVAL" then
        self:call(H.getupval, self:cl(), self:slot(instr.dst), self:imm(instr.index - 1))
      elseif op == "SETUPVAL" then
        self:call(H.setupval, self:cl(), self:imm(instr.index - 1), self:slot(instr.src))
      elseif op == "NEWCELL" then
        local src = instr.src and self:slot(instr.src) or self:null()
        self:call(H.newcell, self:S(), self:cellsptr(instr.dst), src)
      elseif op == "GETCELL" then
        self:call(H.getcell, self:slot(instr.dst), self:cellsptr(instr.cell))
      elseif op == "SETCELL" then
        self:call(H.setcell, self:cellsptr(instr.cell), self:slot(instr.src))
      elseif op == "CLOSURE" then
        local target = self.byid[instr.fid]
        local nup = target and #target.upvalues or 0
        self:call(H.newclosure, self:S(), self:slot(instr.dst), { k = K_FNPTR, fn = instr.fid }, self:imm(nup), self:dataoff(self.desc_off[instr.fid]))
        if target then
          for i, uv in ipairs(target.upvalues) do
            if uv.from_local ~= nil then
              self:call(H.clink_cell, self:slot(instr.dst), self:imm(i - 1), self:cellsptr(uv.from_local))
            else
              self:call(H.clink_up, self:slot(instr.dst), self:imm(i - 1), self:cl(), self:imm((uv.from_upvalue or 1) - 1))
            end
          end
        end
      elseif ARITH_BIN[op] then
        self:call(H[ARITH_BIN[op]], self:S(), self:slot(instr.dst), self:slot(instr.a), self:slot(instr.b))
      elseif ARITH_UN[op] then
        self:call(H[ARITH_UN[op]], self:S(), self:slot(instr.dst), self:slot(instr.a))
      elseif op == "NOT" then
        self:call(H.lnot, self:slot(instr.dst), self:slot(instr.a))
      elseif op == "JMP" then
        if instr.close_to then
          self:emit_setwhere(fn, instr)
          self:call(H.close_to, self:S(), self:fr(), self:imm(instr.close_to))
        end
        self:call(H.hook_count, self:S())
        a:jmp("b:" .. fn.id .. ":" .. instr.target.id)
      elseif op == "JMPIF" or op == "JMPIFNOT" then
        self:call(H.hook_count, self:S())
        self:call(H.truthy, self:slot(instr.cond))
        a:test_r32_r(R.rax, R.rax)
        if op == "JMPIF" then
          a:jcc(A.CC.jne, "b:" .. fn.id .. ":" .. instr.target.id)
        else
          a:jcc(A.CC.je, "b:" .. fn.id .. ":" .. instr.target.id)
        end
      elseif op == "CALL" then
        if instr.callname then
          local noff = self:data_cstr(instr.callname)
          local woff = self:data_cstr(instr.callwhat or "")
          self:call(H.setcallname, self:S(), self:dataoff(noff), self:dataoff(woff), self:imm(0))
        end
        a:mov_r64_m(R.rdi, R.rbp, -8)
        self:emit_arg(R.rsi, self:slot(instr.base))
        if instr.nargs and instr.nargs >= 0 then
          a:mov_r32_imm32(R.rdx, instr.nargs)
        else
          a:mov_r32_m(R.rax, R.rbp, -72)
          a:sub_r32_imm(R.rax, instr.base + 1)
          a:mov_r32_r(R.rdx, R.rax)
        end
        a:mov_r32_imm32(R.rcx, instr.nres)
        a:call_helper(H.call * 8)
        if instr.nres == -1 then
          a:add_r32_imm(R.rax, instr.base)
          a:mov_m32_r(R.rbp, -72, R.rax)
        end
      elseif op == "TAILCALL" then
        if instr.callname then
          local noff = self:data_cstr(instr.callname)
          local woff = self:data_cstr(instr.callwhat or "")
          self:call(H.setcallname, self:S(), self:dataoff(noff), self:dataoff(woff), self:imm(1))
        end
        a:mov_r64_m(R.rdi, R.rbp, -8)
        a:lea_r64_ebp(R.rsi, -200)
        self:emit_arg(R.rdx, self:slot(instr.base))
        if instr.nargs and instr.nargs >= 0 then
          a:mov_r32_imm32(R.rcx, instr.nargs)
        else
          a:mov_r32_m(R.rax, R.rbp, -72)
          a:sub_r32_imm(R.rax, instr.base + 1)
          a:mov_r32_r(R.rcx, R.rax)
        end
        a:call_helper(H.tailcall * 8)
        a:mov_r32_imm32(R.rax, 4294967295)
        a:jmp(epilogue)
      elseif op == "RETURN" then
        a:mov_r64_m(R.rdi, R.rbp, -8)
        a:lea_r64_ebp(R.rsi, -200)
        a:mov_r64_m(R.rdx, R.rbp, -40)
        a:mov_r32_m(R.rcx, R.rbp, -48)
        self:emit_arg(R.r8, self:slot(instr.base))
        if instr.n >= 0 then
          a:mov_r32_imm32(R.r9, instr.n)
        else
          a:mov_r32_m(R.rax, R.rbp, -72)
          a:sub_r32_imm(R.rax, instr.base)
          a:mov_r32_r(R.r9, R.rax)
        end
        a:call_helper(H.ret * 8)
        a:jmp(epilogue)
      elseif op == "VARARG" then
        self:emit_arg(R.rdi, self:argsr())
        self:emit_arg(R.rsi, self:nargsr())
        a:mov_r32_imm32(R.rdx, fn.params or 0)
        self:emit_arg(R.rcx, self:slot(instr.dst))
        a:mov_r32_imm32(R.r8, instr.n)
        a:mov_r32_m(R.r9, R.rbp, -64)
        if instr.dst ~= 0 then a:sub_r32_imm(R.r9, instr.dst) end
        a:call_helper(H.vararg * 8)
        if instr.n == -1 then
          if instr.dst ~= 0 then a:add_r32_imm(R.rax, instr.dst) end
          a:mov_m32_r(R.rbp, -72, R.rax)
        end
      elseif op == "FORPREP" then
        self:call(H.forprep, self:S(), self:slot(instr.base))
        a:test_r32_r(R.rax, R.rax)
        a:jcc(A.CC.je, "b:" .. fn.id .. ":" .. instr.target.id)
      elseif op == "FORLOOP" then
        self:call(H.hook_count, self:S())
        self:call(H.fornext, self:S(), self:slot(instr.base))
        a:test_r32_r(R.rax, R.rax)
        a:jcc(A.CC.jne, "b:" .. fn.id .. ":" .. instr.target.id)
      elseif op == "SETLIST" then
        self:emit_arg(R.rdi, self:S())
        self:emit_arg(R.rsi, self:slot(instr.table))
        a:mov_r32_imm32(R.rdx, instr.start)
        self:emit_arg(R.rcx, self:slot(instr.base))
        if instr.count >= 0 then
          a:mov_r32_imm32(R.r8, instr.count)
        else
          a:mov_r32_m(R.rax, R.rbp, -72)
          a:sub_r32_imm(R.rax, instr.base)
          a:mov_r32_r(R.r8, R.rax)
        end
        a:call_helper(H.setlist * 8)
      elseif op == "TBC" then
        self:call(H.tbc, self:S(), self:fr(), self:imm(instr.slot), self:imm((instr.iscell == 1 or instr.iscell == true) and 1 or 0))
      elseif op == "CLOSE" then
        self:call(H.close_to, self:S(), self:fr(), self:imm(instr.level))
      elseif op == "SCRUB" then
        self:call(H.scrub, self:rptr(), self:imm(instr.base), self:imm(instr.count))
      elseif op == "SCRUBCELL" then
        self:call(H.clearcell, self:cellsptr(instr.slot))
      else
        error("x64 backend: unhandled IR opcode " .. tostring(op))
      end
    end
    if block.next and block.next.id ~= block.id + 1 then
      self:call(H.hook_count, self:S())
      a:jmp("b:" .. fn.id .. ":" .. block.next.id)
    end
  end

  if t0 then prof.record("fast:x64body", os.clock() - t0); t0 = os.clock() end
  -- Fallthrough: pop the frame and return zero results.
  self:call(H.popframe, self:S(), self:fr())
  a:mov_r32_imm32(R.rax, 0)
  a:label(epilogue)
  a:leave()
  a:ret()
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
    .. asm_mod.u32(1)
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
