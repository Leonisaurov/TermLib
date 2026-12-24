-- Minimal AArch64 (AAPCS64, little endian) assembler for the LuaNC direct
-- native backend.  It encodes the instructions emitted by arm64/emit.lua:
-- integer moves/address arithmetic, frame loads/stores, branches,
-- PC-relative data addressing and helper calls through the data-resident
-- pointer table.
--
-- Generated functions keep two callee-saved bases, like the x86-64 backend:
--   x19 = data section base (helper table at offset 0, metadata after it);
--   x20 = current register window r.
-- Helper calls are `ldr x16, [x19, #8*hid]; blr x16`.
-- Kept free of 5.4-only syntax so the compiler stays host-portable.

local M = {}

local char = string.char
local floor = math.floor
local pack = string.pack
local function u32_pure(v)
  v = floor(v) % 4294967296
  return char(v % 256, floor(v / 256) % 256, floor(v / 65536) % 256,
    floor(v / 16777216) % 256)
end
local u32
if pack then
  u32 = function(v) return pack("<I4", floor(v % 4294967296)) end
else
  u32 = u32_pure
end
M.u32 = u32

local MAX_CACHE = 8192
local enc = {}
M.enc = enc

local function memo1(field, key, make)
  local t = enc[field]
  if not t then t = {}; enc[field] = t end
  local v = t[key]
  if v then return v end
  v = make()
  local n = t._n or 0
  if n >= MAX_CACHE then return v end
  t[key] = v
  t._n = n + 1
  return v
end

local function memo2(field, k1, k2, make)
  local t = enc[field]
  if not t then t = {}; enc[field] = t end
  local u = t[k1]
  if not u then
    if (t._n or 0) >= MAX_CACHE * 4 then return make() end
    u = {}; t[k1] = u
  end
  local v = u[k2]
  if v then return v end
  v = make()
  local n = t._n or 0
  if n >= MAX_CACHE * 8 then return v end
  u[k2] = v
  t._n = n + 1
  return v
end

local function W(word)
  return u32(word)
end

-- Instruction words ---------------------------------------------------
function enc.add_imm64(rd, rn, imm12)
  return memo2("add64", rd * 32 + rn, imm12, function()
    return W(0x91000000 + (imm12 % 4096) * 1024 + (rn % 32) * 32 + (rd % 32))
  end)
end
function enc.sub_imm64(rd, rn, imm12)
  return memo2("sub64", rd * 32 + rn, imm12, function()
    return W(0xD1000000 + (imm12 % 4096) * 1024 + (rn % 32) * 32 + (rd % 32))
  end)
end
function enc.add_imm32(rd, rn, imm12)
  return memo2("add32", rd * 32 + rn, imm12, function()
    return W(0x11000000 + (imm12 % 4096) * 1024 + (rn % 32) * 32 + (rd % 32))
  end)
end
function enc.sub_imm32(rd, rn, imm12)
  return memo2("sub32", rd * 32 + rn, imm12, function()
    return W(0x51000000 + (imm12 % 4096) * 1024 + (rn % 32) * 32 + (rd % 32))
  end)
end
function enc.mov64_reg(rd, rn)
  return enc.add_imm64(rd, rn, 0)
end
function enc.mov32_reg(rd, rn)
  return enc.add_imm32(rd, rn, 0)
end
function enc.add_reg64(rd, rn, rm)
  return memo1("addr64", rd * 1024 + rn * 32 + rm, function()
    return W(0x8B000000 + (rm % 32) * 65536 + (rn % 32) * 32 + (rd % 32))
  end)
end
function enc.cmp_w_imm(reg, imm12)
  -- SUBS WZR, Wreg, #imm12
  return memo2("cmpw", reg % 32, imm12 % 4096, function()
    return W(0x71000000 + (imm12 % 4096) * 1024 + (reg % 32) * 32 + 31)
  end)
end
local COND_GE = 10
function enc.csel_w(rd, rn, rm, cond)
  cond = cond or COND_GE
  return memo1("cselw", rd * 4096 + rn * 128 + rm * 4 + cond, function()
    return W(0x1A800000 + (rm % 32) * 65536 + (cond % 16) * 4096 + (rn % 32) * 32 + (rd % 32))
  end)
end
function enc.mov32_imm(rd, value)
  local v = floor(value) % 4294967296
  return memo2("mov32i", rd % 32, v, function()
    local lo = v % 65536
    local hi = floor(v / 65536) % 65536
    local a = W(0x52800000 + (lo % 65536) * 32 + (rd % 32))
    if hi == 0 then return a end
    return a .. W(0x72800000 + 2097152 + (hi % 65536) * 32 + (rd % 32))
  end)
end
function enc.mov64_imm64(rd, bytes)
  return memo1("mov64i", bytes .. char(rd % 32), function()
    local chunks = {}
    for i = 0, 3 do
      local lo = string.byte(bytes, i * 2 + 1) or 0
      local hi = string.byte(bytes, i * 2 + 2) or 0
      chunks[i + 1] = lo + hi * 256
    end
    local base0 = 0xD2800000
    local basek = 0xF2800000
    local out = W(base0 + (chunks[1] % 65536) * 32 + (rd % 32))
    for i = 2, 4 do
      if chunks[i] ~= 0 then
        out = out .. W(basek + (i - 1) * 2097152 + (chunks[i] % 65536) * 32 + (rd % 32))
      end
    end
    return out
  end)
end
local function bit_imm9(disp)
  if disp < -256 or disp > 255 then
    error("arm64 unscaled offset out of range: " .. tostring(disp))
  end
  return disp % 512
end
-- explicit constants verified with llvm-mc:
-- LDUR Xt,[Xn,#simm9] = 0xF8400000 | (imm9&0x1FF)<<12 | Rn<<5 | Rt
-- STUR Xt,[Xn,#simm9] = 0xF8000000 | ...
-- LDUR Wt = 0xB8400000, STUR Wt = 0xB8000000.
function enc.stur_x(rt, disp)
  return memo2("sturx", rt % 32, disp, function()
    return W(0xF8000000 + (bit_imm9(disp) * 4096) + (29 * 32) + (rt % 32))
  end)
end
function enc.ldur_x(rt, disp)
  return memo2("ldurx", rt % 32, disp, function()
    return W(0xF8400000 + (bit_imm9(disp) * 4096) + (29 * 32) + (rt % 32))
  end)
end
function enc.stur_w(rt, disp)
  return memo2("sturw", rt % 32, disp, function()
    return W(0xB8000000 + (bit_imm9(disp) * 4096) + (29 * 32) + (rt % 32))
  end)
end
function enc.ldur_w(rt, disp)
  return memo2("ldurw", rt % 32, disp, function()
    return W(0xB8400000 + (bit_imm9(disp) * 4096) + (29 * 32) + (rt % 32))
  end)
end
-- Frame slots are always stored relative to x29 (frame pointer).
function enc.slot_ptr(rd, off)
  -- x20 + off (slot offsets are multiples of 16, <= 3984)
  return memo2("slotptr", rd % 32, off, function()
    if off <= 4095 then
      return enc.add_imm64(rd, 20, off)
    end
    local t = enc.mov32_imm(9, off)
    return t .. enc.add_reg64(rd, 20, 9)
  end)
end
function enc.frame_addr(rd, disp)
  -- x29 + disp (disp negative, within 4095)
  return memo2("fraddr", rd % 32, disp, function()
    local d = -disp
    if d < 0 or d > 4095 then error("arm64 frame offset out of range") end
    return enc.sub_imm64(rd, 29, d)
  end)
end
function enc.data_addr(rd, off)
  return memo2("dataaddr", rd % 32, off, function()
    if off <= 4095 then
      return enc.add_imm64(rd, 19, off)
    end
    local v = off % 4294967296
    local lo = v % 65536
    local hi = floor(v / 65536) % 65536
    local t = W(0xD2800000 + lo * 32 + 9)
    if hi ~= 0 then
      t = t .. W(0xF2800000 + 2097152 + hi * 32 + 9)
    end
    return t .. enc.add_reg64(rd, 19, 9)
  end)
end
function enc.load_ptr_addr(rd, off)
  -- LDR Xrd, [x19 + off] where off is 8-byte aligned unsigned.
  return memo2("loadptr", rd % 32, off, function()
    if off <= 32760 and off % 8 == 0 then
      return W(0xF9400000 + floor(off / 8) * 1024 + 19 * 32 + (rd % 32))
    end
    local t = enc.mov32_imm(9, off)
    local addr = t .. enc.add_reg64(9, 19, 9)
    return addr .. W(0xF9400000 + 9 * 32 + (rd % 32))
  end)
end
function enc.load_ptr9_addr(rd)
  -- after address computed into x9: ldr xN, [x9]
  return W(0xF9400000 + 9 * 32 + (rd % 32))
end
function enc.helper_call(slot_offset)
  -- slot_offset is the helper-table byte offset (8 * helper index).
  local idx = floor(slot_offset / 8)
  return memo1("helper", idx, function()
    -- ldr x16, [x19, #8*idx]; blr x16
    return W(0xF9400000 + (idx % 4096) * 1024 + 19 * 32 + 16)
      .. W(0xD63F0200)
  end)
end
function enc.blr(rn)
  return W(0xD63F0000 + (rn % 32) * 32)
end
function enc.movn_w(rd, imm16)
  return memo2("movnw", rd % 32, imm16 % 65536, function()
    return W(0x12800000 + ((imm16 % 65536) * 32) + (rd % 32))
  end)
end
function enc.cbz_w_skip(reg, cond)
  -- CBZ/CBNZ Wreg, #+8 (skip the following B instruction)
  return memo1("skip", reg * 2 + (cond and 1 or 0), function()
    local base = cond and 0x35000040 or 0x34000040
    return W(base + (reg % 32))
  end)
end

M.enc.mov_m32_imm = function(base, disp, imm)
  -- stored via STUR in our frame; keep a compatible helper for metadata? no
  return enc.mov32_imm(9, imm)
end

-- Assembler -----------------------------------------------------------
local Asm = {}
Asm.__index = Asm

function M.new()
  return setmetatable({
    parts = {}, len = 0, labels = {}, data = {}, datalen = 0,
    npatch = 0, ppos = {}, ppart = {}, ptype = {}, plabel = {},
  }, Asm)
end

function Asm:raw(s)
  local parts = self.parts
  parts[#parts + 1] = s
  self.len = self.len + #s
end
function Asm:word(w) self:raw(W(w and w or 0)) end
function Asm:label(name) self.labels[name] = self.len end
function Asm:b(label)
  local parts = self.parts
  parts[#parts + 1] = "\0\0\0\0"
  self.len = self.len + 4
  local n = self.npatch + 1
  self.npatch = n
  self.ppos[n] = self.len - 4
  self.ppart[n] = #parts
  self.ptype[n] = 0
  self.plabel[n] = label
end
function Asm:adrp_data_base(rd)
  local parts = self.parts
  parts[#parts + 1] = "\0\0\0\0"
  self.len = self.len + 4
  local n = self.npatch + 1
  self.npatch = n
  self.ppos[n] = self.len - 4
  self.ppart[n] = #parts
  self.ptype[n] = 3
  self.plabel[n] = rd or 19
end
function Asm:add_data_base_low(rd, rn)
  local parts = self.parts
  parts[#parts + 1] = "\0\0\0\0"
  self.len = self.len + 4
  local n = self.npatch + 1
  self.npatch = n
  self.ppos[n] = self.len - 4
  self.ppart[n] = #parts
  self.ptype[n] = 4
  self.plabel[n] = (rd or 19) * 32 + (rn or 19)
end

function Asm:data_align(n)
  if self.datalen % n ~= 0 then
    local pad = n - (self.datalen % n)
    self.data[#self.data + 1] = string.rep("\0", pad)
    self.datalen = self.datalen + pad
  end
  return self.datalen
end
function Asm:data_append(s)
  local off = self.datalen
  self.data[#self.data + 1] = s
  self.datalen = self.datalen + #s
  return off
end
function Asm:data_u64_bytes(b)
  local off = self:data_align(8)
  self.data[#self.data + 1] = b
  self.datalen = self.datalen + #b
  return off
end
function Asm:data_u64(v)
  return self:data_u64_bytes(u32(v) .. u32(floor(v / 4294967296)))
end
function Asm:fixup(kind, dataoff, arg)
  self._fixups = self._fixups or {}
  self._fixups[#self._fixups + 1] = { kind = kind, off = dataoff, arg = arg or 0 }
end
function Asm:fixup_label(kind, dataoff, label)
  self._lfixups = self._lfixups or {}
  self._lfixups[#self._lfixups + 1] = { kind = kind, off = dataoff, label = label }
end

function Asm:finalize()
  if self.len % 8 ~= 0 then
    self:raw("\0\0\0\0")
  end
  local data_start = self.len
  local parts = self.parts
  for i = 1, self.npatch do
    local pos = self.ppos[i]
    local typ = self.ptype[i]
    local word
    if typ == 0 then
      local target = self.labels[self.plabel[i]]
      if not target then error("undefined label " .. tostring(self.plabel[i])) end
      local off = target - pos
      if off % 4 ~= 0 then error("unaligned arm64 branch") end
      local imm = off / 4
      if imm < -33554432 or imm > 33554431 then
        error("arm64 branch out of range")
      end
      word = 0x14000000 + (imm % 67108864)
    elseif typ == 3 then
      local rd = self.plabel[i] % 32
      local pages = floor(data_start / 4096) - floor(pos / 4096)
      local immlo = pages % 4
      local immhi = floor(pages / 4) % 524288
      word = 0x90000000 + immlo * 536870912 + immhi * 32 + rd
    else -- typ 4 add rd, rn, #low
      local sd = self.plabel[i]
      local rd = floor(sd / 32) % 32
      local rn = sd % 32
      local low = data_start % 4096
      word = 0x91000000 + low * 1024 + rn * 32 + rd
    end
    parts[self.ppart[i]] = W(word)
  end
  local code = table.concat(parts)
  local data = table.concat(self.data)
  return code, data, data_start
end

return M
