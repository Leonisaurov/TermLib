-- Direct AArch64 backend for Native Dynamic loading.
--
-- Shares the LuaNC IR, verifier, metadata/descriptor layout, runtime
-- helper ABI and blob container with the x86-64 backend; target-specific
-- pieces are the assembler (arm64/asm.lua) and this encoder.  Generated
-- code follows AAPCS64, keeps the data base in x19 and the value-stack
-- register window in x20, and calls the same 64-entry runtime helper table.

local ir = require("luanc.ir.ir")
local diagnostics = require("luanc.frontend.diagnostics")
local asm_mod = require("luanc.backend.arm64.asm")
local prof = require("luanc.profile")
local A = asm_mod
local E = asm_mod.enc
local floor = math.floor
local char = string.char

local M = {}
local ABI = { 0, 1, 2, 3, 4, 5 } -- x0..x5

local function u64num(v)
  local lo = floor(v) % 4294967296
  local hi = floor(v / 4294967296) % 4294967296
  return asm_mod.u32(lo) .. asm_mod.u32(hi)
end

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
local HELPER_COUNT = 64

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
local SLOT_SPECS, IMM_SPECS, DATA_SPECS, IMM64_SPECS = {}, {}, {}, {}
local CELLPTR_SPECS = {}
local IMM_SPECS_N, DATA_SPECS_N, IMM64_SPECS_N = 0, 0, 0
local SPEC_CACHE_MAX = 4096
local FNPTR_SPECS = {}
local MAY_FAIL = {}
for opname, info in pairs(ir.OPS) do MAY_FAIL[opname] = info.fail == true end
for n = 0, ir.MAX_SLOTS do
  SLOT_SPECS[n] = { k = K_SLOT, n = n, off = n * 16 }
end

local ARITH_BIN = {
  ADD = "add", SUB = "sub", MUL = "mul", DIV = "div", IDIV = "idiv",
  MOD = "mod", POW = "pow", BAND = "band", BOR = "bor", BXOR = "bxor",
  SHL = "shl", SHR = "shr", EQ = "eq", LT = "lt", LE = "le",
  CONCAT = "concat",
}
local ARITH_UN = { UNM = "unm", BNOT = "bnot", LEN = "len" }
local REG_KEYS = { "a", "b", "obj", "table", "key", "value", "src", "base", "cond" }
local ARITH2 = {
  ADD = true, SUB = true, MUL = true, DIV = true, IDIV = true, MOD = true,
  POW = true, BAND = true, BOR = true, BXOR = true, SHL = true, SHR = true,
}

local function cstring_bytes(s) return tostring(s) .. "\0" end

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
  self.fptr_off = {}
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
    -- Code address slot for CLOSURE (runtime fixup kind 1 writes
    -- code_base + label offset after mapping).
    local fslot = asm:data_align(8)
    asm:data_append(Z8)
    asm:fixup_label(1, fslot, "fn:" .. fn.id)
    self.fptr_off[fn.id] = fslot
  end

  -- Entry metadata: normally the wrapper's main chunk (id 0); a dumped
  -- standalone function selects its own id.
  local entry
  if self.opts.entry_id ~= nil then
    entry = self.byid[self.opts.entry_id]
  else
    entry = self.lowered.functions[1]
  end
  if not entry then error("arm64 backend: unknown entry function id " .. tostring(self.opts.entry_id)) end
  self.entry_desc = self.desc_off[entry.id]
  self.entry_id = entry.id
end


function Emitter:slot(n)
  local t = SLOT_SPECS[n]
  if not t then t = { k = K_SLOT, n = n, off = n * 16 }; SLOT_SPECS[n] = t end
  return t
end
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
  local key = (kind == K_IMM64B and "b" or "n") .. bytes
  local t = IMM64_SPECS[key]
  if not t then
    t = { k = kind, v = bytes }
    if IMM64_SPECS_N < SPEC_CACHE_MAX then IMM64_SPECS[key] = t; IMM64_SPECS_N = IMM64_SPECS_N + 1 end
  end
  return t
end
function Emitter:S() return SPEC_S end
function Emitter:null() return SPEC_NULL end
function Emitter:fr() return SPEC_FR end
function Emitter:cellsptr(n)
  local disp = self:cells_disp(n)
  local t = CELLPTR_SPECS[disp]
  if not t then t = { k = K_CELLSPTR, disp = disp }; CELLPTR_SPECS[disp] = t end
  return t
end
function Emitter:fnptr(fid)
  local t = FNPTR_SPECS[fid]
  if not t then t = { k = K_FNPTR, fn = fid }; FNPTR_SPECS[fid] = t end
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

local int64_bytes, double_bytes
do
  local INT64_CACHE, INT64_CACHE_N = {}, 0
  int64_bytes = function(text)
    text = tostring(text)
    local cached = INT64_CACHE[text]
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
    if INT64_CACHE_N < 4096 then INT64_CACHE[text] = out; INT64_CACHE_N = INT64_CACHE_N + 1 end
    return out
  end
  local DC, DN = {}, 0
  double_bytes = function(v)
    local cached = DC[v]
    if cached then return cached end
    if not string.pack then error("the arm64 backend requires string.pack") end
    local out = string.pack("<d", v)
    if DN < 4096 then DC[v] = out; DN = DN + 1 end
    return out
  end
end

function Emitter:arg_bytes(reg, spec)
  local k = spec.k
  if k == K_SLOT then return E.slot_ptr(reg, spec.off)
  elseif k == K_S then return E.ldur_x(reg, -8)
  elseif k == K_IMM then return E.mov32_imm(reg, spec.v)
  elseif k == K_DATA then return E.data_addr(reg, spec.off)
  elseif k == K_CL then return E.ldur_x(reg, -16)
  elseif k == K_FR then return E.frame_addr(reg, -200)
  elseif k == K_CELLSPTR then return E.frame_addr(reg, spec.disp)
  elseif k == K_NULL then return E.mov32_imm(reg, 0)
  elseif k == K_IMM64B or k == K_IMM64N then return E.mov64_imm64(reg, spec.v)
  elseif k == K_ARGS then return E.ldur_x(reg, -24)
  elseif k == K_OUT then return E.ldur_x(reg, -40)
  elseif k == K_OUTCAP then return E.ldur_w(reg, -48)
  elseif k == K_NARGS then return E.ldur_w(reg, -32)
  elseif k == K_FSIZE then return E.ldur_w(reg, -64)
  elseif k == K_TOP then return E.ldur_w(reg, -72)
  elseif k == K_RPTR then return E.mov64_reg(reg, 20)
  elseif k == K_FNPTR then return E.load_ptr_addr(reg, self.fptr_off[spec.fn])
  elseif k == K_CELLSVAL then
    return E.frame_addr(reg, spec.disp) .. asm_mod.u32(0xF9400000 + reg * 32 + reg)
  end
  error("arm64 arg kind " .. tostring(k))
end

function Emitter:call(hid, a, b, c, d, e, f)
  local t = {}
  if a then t[#t + 1] = self:arg_bytes(ABI[1], a) end
  if b then t[#t + 1] = self:arg_bytes(ABI[2], b) end
  if c then t[#t + 1] = self:arg_bytes(ABI[3], c) end
  if d then t[#t + 1] = self:arg_bytes(ABI[4], d) end
  if e then t[#t + 1] = self:arg_bytes(ABI[5], e) end
  if f then t[#t + 1] = self:arg_bytes(ABI[6], f) end
  t[#t + 1] = E.helper_call(hid * 8)
  self.asm:raw(table.concat(t))
end

function Emitter:emit_setwhere(fn, instr)
  if not instr.line or instr.line == self.lastline then return end
  self.lastline = instr.line
  self.varinfo_clean = true
  local off = self:data_where(fn, instr.line)
  self:call(H.setwhere, self:S(), self:dataoff(off), self:imm(instr.line))
end

function Emitter:emit_varinfo_map(map, idx, op)
  local m = map[idx]
  if m then
    local off = self:data_varinfo(m)
    self:call(H.varinfo, self:S(), self:dataoff(off))
    self.varinfo_clean = false
  elseif MAY_FAIL[op] then
    if not self.varinfo_clean then self:call(H.varinfo, self:S(), self:null()) end
  end
end

local HANDLERS

function Emitter:emit_function(fn)
  local a = self.asm
  local t0 = prof.enabled() and os.clock() or nil
  self.cur_fn = fn
  local nslots = fn.nslots or 0
  local framesize = nslots
  local C = math.max(nslots, 1) * 8
  self.cell_count[fn.id] = math.max(nslots, 1)
  local frame_size = math.ceil((200 + C + 16) / 16) * 16
  self.frame_size = frame_size
  if frame_size > 4095 then error("arm64 frame too large") end

  a:label("fn:" .. fn.id)
  -- Prologue: save fp/lr and callee-saved x19/x20, establish frame.
  a:raw(asm_mod.u32(0xA9BF7BFD) -- stp x29, x30, [sp, #-16]!
    .. E.add_imm64(29, 31, 0)   -- mov x29, sp
    .. E.sub_imm64(31, 31, frame_size) -- sub sp, sp, #frame_size
    .. asm_mod.u32(0xA90053F3)) -- stp x19, x20, [sp]
  a:raw(E.stur_x(0, -8) .. E.stur_x(1, -16) .. E.stur_x(2, -24)
    .. E.stur_w(3, -32) .. E.stur_x(4, -40) .. E.stur_w(5, -48))
  a:adrp_data_base(19)
  a:add_data_base_low(19, 19)

  local params = fn.params or 0
  if fn.is_vararg then
    local b = E.ldur_w(9, -32)
    if params ~= 0 then b = b .. E.sub_imm32(9, 9, params) end
    b = b .. E.mov32_imm(10, 0) .. E.cmp_w_imm(9, 0) .. E.csel_w(9, 9, 10, 10)
    if framesize ~= 0 then b = b .. E.add_imm32(9, 9, framesize) end
    b = b .. E.stur_w(9, -64)
    a:raw(b)
  else
    a:raw(E.mov32_imm(9, framesize) .. E.stur_w(9, -64))
  end

  local fsize_reg = fn.is_vararg and E.ldur_w(1, -64) or E.mov32_imm(1, framesize)
  local fsize_rcx = fn.is_vararg and E.ldur_w(3, -64) or E.mov32_imm(3, framesize)
  -- r = lnc_stack_alloc(S, fsize)
  a:raw(E.ldur_x(0, -8) .. fsize_reg .. E.helper_call(H.stack_alloc * 8)
    .. E.stur_x(0, -56) .. E.mov64_reg(20, 0))
  if fn.has_cells then
    a:raw(E.frame_addr(0, -(200 + C)) .. E.mov32_imm(1, framesize > 0 and framesize or 1)
      .. E.helper_call(H.zerocells * 8))
  end
  -- initregs(r, fsize)
  a:raw(E.mov64_reg(0, 20) .. fsize_reg .. E.helper_call(H.initregs * 8))
  -- setparams(r, params, args, nargs)
  a:raw(E.mov64_reg(0, 20) .. E.mov32_imm(1, params) .. E.ldur_x(2, -24)
    .. E.ldur_w(3, -32) .. E.helper_call(H.setparams * 8))
  -- pushframe(S, &fr, r, n, cells, ncells)
  local cellsargs = fn.has_cells
    and (E.frame_addr(4, -(200 + C)) .. E.mov32_imm(5, framesize > 0 and framesize or 1))
    or (E.mov32_imm(4, 0) .. E.mov32_imm(5, 0))
  a:raw(E.ldur_x(0, -8) .. E.frame_addr(1, -200) .. E.mov64_reg(2, 20)
    .. fsize_rcx .. cellsargs .. E.helper_call(H.pushframe * 8))
  -- fr.cl = cl
  a:raw(E.frame_addr(0, -200) .. E.ldur_x(1, -16) .. E.helper_call(H.setframecl * 8))
  if fn.env_slot then
    if self.opts.env_upvalue then
      a:raw(E.ldur_x(0, -16) .. E.slot_ptr(1, fn.env_slot * 16) .. E.mov32_imm(2, 0)
        .. E.helper_call(H.getupval * 8))
    else
      a:raw(E.ldur_x(0, -8) .. E.slot_ptr(1, fn.env_slot * 16) .. E.helper_call(H.setenv * 8))
    end
  end
  a:raw(E.ldur_x(0, -8) .. E.helper_call(H.entry_hook * 8))
  a:raw(E.mov32_imm(9, 0) .. E.stur_w(9, -72))

  if t0 then prof.record("fast:arm64prologue", os.clock() - t0); t0 = os.clock() end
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
  if t0 then prof.record("fast:arm64varinfo", os.clock() - t0); t0 = os.clock() end
  local epilogue = "ep:" .. fn.id

  for _, block in ipairs(fn.blocks) do
    a:label("b:" .. fn.id .. ":" .. block.id)
    self.varinfo_clean = false
    local vmap = varinfos[block.id] or {}
    for idx, instr in ipairs(block.instrs) do
      local op = instr.op
      if instr.line and instr.line ~= self.lastline then self:emit_setwhere(fn, instr) end
      self:emit_varinfo_map(vmap, idx, op)
      local handler = HANDLERS[op]
      if not handler then error("arm64 backend: unhandled IR opcode " .. tostring(op)) end
      handler(self, fn, instr, a, epilogue)
    end
    if block.next and block.next.id ~= block.id + 1 then
      self:call(H.hook_count, self:S())
      a:b("b:" .. fn.id .. ":" .. block.next.id)
    end
  end

  if t0 then prof.record("fast:arm64body", os.clock() - t0) end
  self:call(H.popframe, self:S(), self:fr())
  a:raw(E.mov32_imm(0, 0))
  a:label(epilogue)
  a:raw(asm_mod.u32(0xA94053F3)   -- ldp x19, x20, [sp]
    .. asm_mod.u32(0x910003BF)    -- mov sp, x29
    .. asm_mod.u32(0xA8C17BFD)    -- ldp x29, x30, [sp], #16
    .. asm_mod.u32(0xD65F03C0))   -- ret
end

HANDLERS = {}
local function h_move(self, fn, instr, a)
  self:call(H.move, self:slot(instr.dst), self:slot(instr.src))
end
HANDLERS.MOVE = h_move
local function h_loadk(self, fn, instr, a)
  local c = fn.consts[instr.k]
  if c.kind == "nil" then
    self:call(H.loadnil, self:slot(instr.dst))
  elseif c.kind == "bool" then
    self:call(H.loadbool, self:slot(instr.dst), self:imm(c.value and 1 or 0))
  elseif c.kind == "int" then
    self:call(H.loadint, self:slot(instr.dst), self:imm64(K_IMM64B, int64_bytes(c.text)))
  elseif c.kind == "num" then
    self:call(H.loadnumbits, self:slot(instr.dst), self:imm64(K_IMM64B, double_bytes(c.value)))
  elseif c.kind == "str" then
    local off = self:data_str(c.value)
    self:call(H.loadstr, self:S(), self:slot(instr.dst), self:dataoff(off), self:imm(#c.value))
  else
    error("arm64 backend: unknown constant kind " .. tostring(c.kind))
  end
end
HANDLERS.LOADK = h_loadk
local function h_loadnil(self, fn, instr, a)
  self:call(H.loadnil, self:slot(instr.dst))
end
HANDLERS.LOADNIL = h_loadnil
local function h_newtable(self, fn, instr, a)
  self:call(H.newtable, self:S(), self:slot(instr.dst))
end
HANDLERS.NEWTABLE = h_newtable
local function h_gettable(self, fn, instr, a)
  self:call(H.gettable, self:S(), self:slot(instr.dst), self:slot(instr.obj), self:slot(instr.key))
end
HANDLERS.GETTABLE = h_gettable
local function h_settable(self, fn, instr, a)
  self:call(H.settable, self:S(), self:slot(instr.table), self:slot(instr.key), self:slot(instr.value))
end
HANDLERS.SETTABLE = h_settable
local function h_getfield(self, fn, instr, a)
  local c = fn.consts[instr.k]
  local off = self:data_str(c.value)
  self:call(H.getfield, self:S(), self:slot(instr.dst), self:slot(instr.obj),
    self:dataoff(off), self:imm(#c.value))
end
HANDLERS.GETFIELD = h_getfield
local function h_setfield(self, fn, instr, a)
  local c = fn.consts[instr.k]
  local off = self:data_str(c.value)
  self:call(H.setfield, self:S(), self:slot(instr.obj), self:dataoff(off),
    self:imm(#c.value), self:slot(instr.src))
end
HANDLERS.SETFIELD = h_setfield
local function h_getupval(self, fn, instr, a)
  self:call(H.getupval, self:cl(), self:slot(instr.dst), self:imm(instr.index - 1))
end
HANDLERS.GETUPVAL = h_getupval
local function h_setupval(self, fn, instr, a)
  self:call(H.setupval, self:cl(), self:imm(instr.index - 1), self:slot(instr.src))
end
HANDLERS.SETUPVAL = h_setupval
local function h_newcell(self, fn, instr, a)
  local src = instr.src and self:slot(instr.src) or self:null()
  self:call(H.newcell, self:S(), self:cellsptr(instr.dst), src)
end
HANDLERS.NEWCELL = h_newcell
local function h_getcell(self, fn, instr, a)
  self:call(H.getcell, self:slot(instr.dst), self:cellsptr(instr.cell))
end
HANDLERS.GETCELL = h_getcell
local function h_setcell(self, fn, instr, a)
  self:call(H.setcell, self:cellsptr(instr.cell), self:slot(instr.src))
end
HANDLERS.SETCELL = h_setcell
local function h_closure(self, fn, instr, a)
  local target = self.byid[instr.fid]
  local nup = target and #target.upvalues or 0
  self:call(H.newclosure, self:S(), self:slot(instr.dst), self:fnptr(instr.fid),
    self:imm(nup), self:dataoff(self.desc_off[instr.fid]))
  if target then
    for i, uv in ipairs(target.upvalues) do
      if uv.from_local ~= nil then
        self:call(H.clink_cell, self:slot(instr.dst), self:imm(i - 1), self:cellsptr(uv.from_local))
      else
        self:call(H.clink_up, self:slot(instr.dst), self:imm(i - 1), self:cl(),
          self:imm((uv.from_upvalue or 1) - 1))
      end
    end
  end
end
HANDLERS.CLOSURE = h_closure
for opname, hname in pairs(ARITH_BIN) do
  local hid = H[hname]
  HANDLERS[opname] = function(self, fn, instr, a)
    self:call(hid, self:S(), self:slot(instr.dst), self:slot(instr.a), self:slot(instr.b))
  end
end
for opname, hname in pairs(ARITH_UN) do
  local hid = H[hname]
  HANDLERS[opname] = function(self, fn, instr, a)
    self:call(hid, self:S(), self:slot(instr.dst), self:slot(instr.a))
  end
end
local function h_lnot(self, fn, instr, a)
  self:call(H.lnot, self:slot(instr.dst), self:slot(instr.a))
end
HANDLERS.NOT = h_lnot

local function branch_if_truthy(self, a, fn, target, truthy)
  -- Helper result in w0.  Two-instruction long conditional branch:
  -- skip the following B when the condition is false, then B target.
  if truthy then
    a:raw(E.cbz_w_skip(0, false)) -- cbz w0, +8
  else
    a:raw(E.cbz_w_skip(0, true))  -- cbnz w0, +8
  end
  a:b("b:" .. fn.id .. ":" .. target.id)
end

local function h_jmp(self, fn, instr, a)
  if instr.close_to then
    self:emit_setwhere(fn, instr)
    self:call(H.close_to, self:S(), self:fr(), self:imm(instr.close_to))
  end
  self:call(H.hook_count, self:S())
  a:b("b:" .. fn.id .. ":" .. instr.target.id)
end
HANDLERS.JMP = h_jmp
local function h_jmpif(self, fn, instr, a)
  self:call(H.hook_count, self:S())
  self:call(H.truthy, self:slot(instr.cond))
  branch_if_truthy(self, a, fn, instr.target, true)
end
HANDLERS.JMPIF = h_jmpif
local function h_jmpifnot(self, fn, instr, a)
  self:call(H.hook_count, self:S())
  self:call(H.truthy, self:slot(instr.cond))
  branch_if_truthy(self, a, fn, instr.target, false)
end
HANDLERS.JMPIFNOT = h_jmpifnot

local function h_call(self, fn, instr, a)
  if instr.callname then
    local noff = self:data_cstr(instr.callname)
    local woff = self:data_cstr(instr.callwhat or "")
    self:call(H.setcallname, self:S(), self:dataoff(noff), self:dataoff(woff), self:imm(0))
  end
  local nargs = instr.nargs
  if nargs and nargs >= 0 then
    self:call(H.call, self:S(), self:slot(instr.base), self:imm(nargs), self:imm(instr.nres))
  else
    local t = {
      self:arg_bytes(0, self:S()), self:arg_bytes(1, self:slot(instr.base)),
      E.ldur_w(2, -72), E.sub_imm32(2, 2, instr.base + 1),
      self:arg_bytes(3, self:imm(instr.nres)), E.helper_call(H.call * 8),
    }
    a:raw(table.concat(t))
  end
  if instr.nres == -1 then
    a:raw(E.add_imm32(0, 0, instr.base) .. E.stur_w(0, -72))
  end
end
HANDLERS.CALL = h_call

local function h_tailcall(self, fn, instr, a, epilogue)
  if instr.callname then
    local noff = self:data_cstr(instr.callname)
    local woff = self:data_cstr(instr.callwhat or "")
    self:call(H.setcallname, self:S(), self:dataoff(noff), self:dataoff(woff), self:imm(1))
  end
  local t = { E.ldur_x(0, -8), E.frame_addr(1, -200), self:arg_bytes(2, self:slot(instr.base)) }
  if instr.nargs and instr.nargs >= 0 then
    t[#t + 1] = E.mov32_imm(3, instr.nargs)
  else
    t[#t + 1] = E.ldur_w(3, -72)
    t[#t + 1] = E.sub_imm32(3, 3, instr.base + 1)
  end
  t[#t + 1] = E.helper_call(H.tailcall * 8)
  t[#t + 1] = E.movn_w(0, 0)
  a:raw(table.concat(t))
  a:b(epilogue)
end
HANDLERS.TAILCALL = h_tailcall

local function h_return(self, fn, instr, a, epilogue)
  local t = { E.ldur_x(0, -8), E.frame_addr(1, -200), E.ldur_x(2, -40), E.ldur_w(3, -48),
    self:arg_bytes(4, self:slot(instr.base)) }
  if instr.n >= 0 then
    t[#t + 1] = E.mov32_imm(5, instr.n)
  else
    t[#t + 1] = E.ldur_w(5, -72)
    t[#t + 1] = E.sub_imm32(5, 5, instr.base)
  end
  t[#t + 1] = E.helper_call(H.ret * 8)
  a:raw(table.concat(t))
  a:b(epilogue)
end
HANDLERS.RETURN = h_return

local function h_vararg(self, fn, instr, a)
  local t = {
    self:arg_bytes(0, self.argsr()), self:arg_bytes(1, self.nargsr()),
    E.mov32_imm(2, fn.params or 0), self:arg_bytes(3, self:slot(instr.dst)),
    E.mov32_imm(4, instr.n), E.ldur_w(5, -64),
  }
  if instr.dst ~= 0 then t[#t + 1] = E.sub_imm32(5, 5, instr.dst) end
  t[#t + 1] = E.helper_call(H.vararg * 8)
  if instr.n == -1 then
    if instr.dst ~= 0 then t[#t + 1] = E.add_imm32(0, 0, instr.dst) end
    t[#t + 1] = E.stur_w(0, -72)
  end
  a:raw(table.concat(t))
end
HANDLERS.VARARG = h_vararg

local function h_forprep(self, fn, instr, a)
  self:call(H.forprep, self:S(), self:slot(instr.base))
  branch_if_truthy(self, a, fn, instr.target, false)
end
HANDLERS.FORPREP = h_forprep
local function h_forloop(self, fn, instr, a)
  self:call(H.hook_count, self:S())
  self:call(H.fornext, self:S(), self:slot(instr.base))
  branch_if_truthy(self, a, fn, instr.target, true)
end
HANDLERS.FORLOOP = h_forloop

local function h_setlist(self, fn, instr, a)
  local t = {
    self:arg_bytes(0, self:S()), self:arg_bytes(1, self:slot(instr.table)),
    E.mov32_imm(2, instr.start), self:arg_bytes(3, self:slot(instr.base)),
  }
  if instr.count >= 0 then
    t[#t + 1] = E.mov32_imm(4, instr.count)
  else
    t[#t + 1] = E.ldur_w(4, -72)
    t[#t + 1] = E.sub_imm32(4, 4, instr.base)
  end
  t[#t + 1] = E.helper_call(H.setlist * 8)
  a:raw(table.concat(t))
end
HANDLERS.SETLIST = h_setlist

local function h_tbc(self, fn, instr, a)
  self:call(H.tbc, self:S(), self:fr(), self:imm(instr.slot),
    self:imm((instr.iscell == 1 or instr.iscell == true) and 1 or 0))
end
HANDLERS.TBC = h_tbc
local function h_close(self, fn, instr, a)
  self:call(H.close_to, self:S(), self:fr(), self:imm(instr.level))
end
HANDLERS.CLOSE = h_close
local function h_scrub(self, fn, instr, a)
  self:call(H.scrub, self:rptr(), self:imm(instr.base), self:imm(instr.count))
end
HANDLERS.SCRUB = h_scrub
local function h_scrubcell(self, fn, instr, a)
  self:call(H.clearcell, self:cellsptr(instr.slot))
end
HANDLERS.SCRUBCELL = h_scrubcell

function Emitter:run()
  local timed = prof.enabled()
  local t0 = timed and os.clock() or nil
  self:build_metadata()
  if timed then prof.record("fast:arm64meta", os.clock() - t0); t0 = os.clock() end
  for _, fn in ipairs(self.fns) do self:emit_function(fn) end
  if timed then prof.record("fast:arm64funcs", os.clock() - t0); t0 = os.clock() end
  local asm = self.asm
  local entry_code = asm.labels["fn:" .. self.entry_id]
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
  local fixups = {}
  for _, f in ipairs(asm._fixups or {}) do
    fixups[#fixups + 1] = { kind = f.kind, off = f.off, arg = f.arg }
  end
  for _, f in ipairs(asm._lfixups or {}) do
    local target = asm.labels[f.label]
    if not target then error("arm64: undefined fixup label " .. tostring(f.label)) end
    fixups[#fixups + 1] = { kind = f.kind, off = f.off, arg = target }
  end
  local header = "LNCJIT1\0"
    .. asm_mod.u32(3)
    .. asm_mod.u32(#code)
    .. asm_mod.u32(#data)
    .. asm_mod.u32(#fixups)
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
  if timed then prof.record("fast:arm64finalize", os.clock() - t0); t0 = os.clock() end
  local fx = {}
  for _, f in ipairs(fixups) do
    fx[#fx + 1] = asm_mod.u32(f.kind) .. asm_mod.u32(f.off) .. u64num(f.arg)
  end
  local out = header .. code .. data .. table.concat(fx)
  if timed then prof.record("fast:arm64blob", os.clock() - t0) end
  return out
end

function M.emit(lowered, opts)
  local e = Emitter:new(lowered, opts)
  return e:run()
end

return M
