-- Minimal x86-64 (System V, little endian) assembler for the LuaNC
-- direct native backend.  It only implements the instructions the IR
-- lowering emits: register/stack data movement, direct and conditional
-- jumps, data references and calls through the helper table.
--
-- Generated functions keep two callee-saved bases in registers:
--   r12 = data section base (helper table at offset 0, constants/metadata
--         after it), so helper calls are fixed `call [r12+8*hid]` bytes and
--         data references carry an emit-time displacement;
--   r13 = current register window `r`.
-- This removes almost every per-instruction relocation and lets the
-- emitter memoize whole instruction encodings across chunks.  Both
-- registers are saved/restored by the function prologue/epilogue.
--
-- Kept free of 5.4-only syntax so the compiler stays host-portable.

local M = {}

local char = string.char
local floor = math.floor

local R = {
  rax = 0, rcx = 1, rdx = 2, rbx = 3, rsp = 4, rbp = 5, rsi = 6, rdi = 7,
  r8 = 8, r9 = 9, r10 = 10, r11 = 11, r12 = 12, r13 = 13, r14 = 14, r15 = 15,
}
M.R = R

local pack = string.pack
local function u32_pure(v)
  v = floor(v) % 4294967296
  return char(v % 256, floor(v / 256) % 256, floor(v / 65536) % 256,
    floor(v / 16777216) % 256)
end
local u32
if pack then
  u32 = function(v)
    return pack("<I4", floor(v % 4294967296))
  end
else
  u32 = u32_pure
end
M.u32 = u32

local function u64_from_number(v)
  local lo = floor(v) % 4294967296
  local hi = floor(v / 4294967296) % 4294967296
  return u32(lo) .. u32(hi)
end
M.u64_num = u64_from_number

local function rex(w, r, x, b)
  return 0x40 + (w and 8 or 0) + (r and 4 or 0) + (x and 2 or 0) + (b and 1 or 0)
end

-- ---- Memoized byte encoders (module-level, bounded) -----------------
--
-- Invalidations never happen: every byte sequence is a pure function of
-- its operands.  Caches are bounded so a long-lived host compiling many
-- chunks does not accumulate unbounded metadata.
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

local function mov_r64_m_bytes(reg, base, disp)
  local rex_b = 0x48 + (reg >= 8 and 4 or 0) + (base >= 8 and 1 or 0)
  local rm = base % 8
  local modrm = 0x80 + (reg % 8) * 8 + rm
  if rm == 4 then
    return char(rex_b, 0x8B, modrm, 0x24) .. u32(disp)
  end
  return char(rex_b, 0x8B, modrm) .. u32(disp)
end
function enc.mov_r64_m(reg, base, disp)
  return memo2("m64m", reg * 16 + base, disp,
    function() return mov_r64_m_bytes(reg, base, disp) end)
end

local function mov_r32_m_bytes(reg, base, disp)
  local rex_b = 0x40 + (reg >= 8 and 4 or 0) + (base >= 8 and 1 or 0)
  local rm = base % 8
  local modrm = 0x80 + (reg % 8) * 8 + rm
  local head = rex_b == 0x40 and char(0x8B, modrm) or char(rex_b, 0x8B, modrm)
  if rm == 4 then head = head .. char(0x24) end
  return head .. u32(disp)
end
function enc.mov_r32_m(reg, base, disp)
  return memo2("m32m", reg * 16 + base, disp,
    function() return mov_r32_m_bytes(reg, base, disp) end)
end

local function mov_m64_r_bytes(base, disp, reg)
  local rex_b = 0x48 + (reg >= 8 and 4 or 0) + (base >= 8 and 1 or 0)
  local rm = base % 8
  local modrm = 0x80 + (reg % 8) * 8 + rm
  if rm == 4 then
    return char(rex_b, 0x89, modrm, 0x24) .. u32(disp)
  end
  return char(rex_b, 0x89, modrm) .. u32(disp)
end
function enc.mov_m64_r(base, disp, reg)
  return memo2("m64r", base * 16 + reg, disp,
    function() return mov_m64_r_bytes(base, disp, reg) end)
end

local function mov_m32_r_bytes(base, disp, reg)
  local rex_b = 0x40 + (reg >= 8 and 4 or 0) + (base >= 8 and 1 or 0)
  local rm = base % 8
  local modrm = 0x80 + (reg % 8) * 8 + rm
  local head = rex_b == 0x40 and char(0x89, modrm) or char(rex_b, 0x89, modrm)
  if rm == 4 then head = head .. char(0x24) end
  return head .. u32(disp)
end
function enc.mov_m32_r(base, disp, reg)
  return memo2("m32r", base * 16 + reg, disp,
    function() return mov_m32_r_bytes(base, disp, reg) end)
end

local function lea_base_disp_bytes(reg, base, disp)
  local rex_b = 0x48 + (reg >= 8 and 4 or 0) + (base >= 8 and 1 or 0)
  local rm = base % 8
  local modrm = 0x80 + (reg % 8) * 8 + rm
  if rm == 4 then
    return char(rex_b, 0x8D, modrm, 0x24) .. u32(disp)
  end
  return char(rex_b, 0x8D, modrm) .. u32(disp)
end
function enc.lea_base_disp(reg, base, disp)
  return memo2("lea", reg * 16 + base, disp,
    function() return lea_base_disp_bytes(reg, base, disp) end)
end

local function mov_r64_r_bytes(dst, src)
  local rex_b = 0x48 + (src >= 8 and 4 or 0) + (dst >= 8 and 1 or 0)
  return char(rex_b, 0x89, 0xC0 + (src % 8) * 8 + (dst % 8))
end
function enc.mov_r64_r(dst, src)
  return memo1("r64r", dst * 16 + src, function() return mov_r64_r_bytes(dst, src) end)
end

local function mov_r32_r_bytes(dst, src)
  local rex_b = 0x40 + (src >= 8 and 4 or 0) + (dst >= 8 and 1 or 0)
  local modrm = 0xC0 + (src % 8) * 8 + (dst % 8)
  local head = rex_b == 0x40 and char(0x89, modrm) or char(rex_b, 0x89, modrm)
  return head
end
function enc.mov_r32_r(dst, src)
  return memo1("r32r", dst * 16 + src, function() return mov_r32_r_bytes(dst, src) end)
end

local function mov_r32_imm32_bytes(reg, value)
  local rex_b = 0x40 + (reg >= 8 and 1 or 0)
  local head = rex_b == 0x40 and char(0xB8 + (reg % 8)) or char(rex_b, 0xB8 + (reg % 8))
  return head .. u32(value)
end
function enc.mov_r32_imm32(reg, value)
  return memo2("i32", reg % 16, floor(value % 4294967296),
    function() return mov_r32_imm32_bytes(reg, value) end)
end

local function mov_r64_imm64_bytes(reg, value)
  local rex_b = 0x48 + (reg >= 8 and 1 or 0)
  return char(rex_b, 0xB8 + (reg % 8)) .. value
end
function enc.mov_r64_imm64(reg, bytes)
  return memo1("i64", bytes .. char(reg),
    function() return mov_r64_imm64_bytes(reg, bytes) end)
end

local function xor_r32_bytes(reg)
  local rex_b = 0x40 + (reg >= 8 and 5 or 0)
  local modrm = 0xC0 + (reg % 8) * 8 + (reg % 8)
  if rex_b == 0x40 then return char(0x31, modrm) end
  return char(rex_b, 0x31, modrm)
end
function enc.xor_r32(reg)
  return memo1("xor", reg, function() return xor_r32_bytes(reg) end)
end

local function add_r64_imm_bytes(reg, imm)
  local rex_b = 0x48 + (reg >= 8 and 1 or 0)
  return char(rex_b, 0x81, 0xC0 + (reg % 8)) .. u32(imm)
end
function enc.add_r64_imm(reg, imm)
  return memo2("add", reg, imm, function() return add_r64_imm_bytes(reg, imm) end)
end

local function mov_m32_imm_bytes(base, disp, imm)
  local rex_b = (base >= 8 and 0x41 or 0x40)
  local rm = base % 8
  local mod = 0x80 + rm
  local head = rex_b == 0x40 and char(0xC7, mod) or char(rex_b, 0xC7, mod)
  if rm == 4 then head = head .. char(0x24) end
  return head .. u32(disp) .. u32(imm)
end
function enc.mov_m32_imm(base, disp, imm)
  return memo2("m32i", base % 16, disp * 4294967296 + floor(imm % 4294967296),
    function() return mov_m32_imm_bytes(base, disp, imm) end)
end

local function sub_rsp_bytes(imm)
  return char(0x48, 0x81, 0xEC) .. u32(imm)
end
function enc.sub_rsp(imm)
  return memo1("subrsp", floor(imm % 4294967296),
    function() return sub_rsp_bytes(imm) end)
end

local function add_r32_imm_bytes(reg, imm)
  local rex_b = 0x40 + (reg >= 8 and 1 or 0)
  local modrm = 0xC0 + (reg % 8)
  local head = rex_b == 0x40 and char(0x81, modrm) or char(rex_b, 0x81, modrm)
  return head .. u32(imm)
end
function enc.add_r32_imm(reg, imm)
  return memo2("add32", reg % 16, floor(imm % 4294967296),
    function() return add_r32_imm_bytes(reg, imm) end)
end

local function sub_r32_imm_bytes(reg, imm)
  local rex_b = 0x40 + (reg >= 8 and 1 or 0)
  local modrm = 0xE8 + (reg % 8)
  local head = rex_b == 0x40 and char(0x81, modrm) or char(rex_b, 0x81, modrm)
  return head .. u32(imm)
end
function enc.sub_r32_imm(reg, imm)
  return memo2("sub32", reg % 16, floor(imm % 4294967296),
    function() return sub_r32_imm_bytes(reg, imm) end)
end

local function call_helper_bytes(slot)
  -- call qword ptr [r12 + disp32] (the helper table is at data offset 0)
  return "\x41\xFF\x94\x24" .. u32(slot)
end
function enc.call_helper(slot)
  return memo1("call", slot, function() return call_helper_bytes(slot) end)
end

-- Fixed single-register/data-base loads used by emit_arg.
function enc.s_reg(reg) return enc.mov_r64_m(reg, R.rbp, -8) end
function enc.cl_reg(reg) return enc.mov_r64_m(reg, R.rbp, -16) end
function enc.args_reg(reg) return enc.mov_r64_m(reg, R.rbp, -24) end
function enc.out_reg(reg) return enc.mov_r64_m(reg, R.rbp, -40) end
function enc.outcap_reg(reg) return enc.mov_r32_m(reg, R.rbp, -48) end
function enc.nargs_reg(reg) return enc.mov_r32_m(reg, R.rbp, -32) end
function enc.fsize_reg(reg) return enc.mov_r32_m(reg, R.rbp, -64) end
function enc.top_reg(reg) return enc.mov_r32_m(reg, R.rbp, -72) end
function enc.rptr_reg(reg) return enc.mov_r64_r(reg, R.r13) end
function enc.fr_reg(reg) return enc.lea_base_disp(reg, R.rbp, -200) end
function enc.data_reg(reg, off) return enc.lea_base_disp(reg, R.r12, off) end
function enc.cellsval_reg(reg, disp) return enc.mov_r64_m(reg, R.rbp, disp) end
function enc.cellsptr_reg(reg, disp) return enc.lea_base_disp(reg, R.rbp, disp) end
function enc.null_reg(reg) return enc.xor_r32(reg) end
function enc.slot_reg(reg, off)
  if off == 0 then return enc.mov_r64_r(reg, R.r13) end
  return enc.lea_base_disp(reg, R.r13, off)
end

-- ---- Assembler instance ---------------------------------------------
local Asm = {}
Asm.__index = Asm

function M.new()
  return setmetatable({
    parts = {}, len = 0, labels = {}, data = {}, datalen = 0,
    npatch = 0, ppos = {}, ppart = {}, pkind = {}, plabel = {}, pdata = {},
  }, Asm)
end

function Asm:raw(s)
  local n = #s
  local parts = self.parts
  parts[#parts + 1] = s
  self.len = self.len + n
end

function Asm:byte(b) self:raw(char(b % 256)) end
function Asm:u32(v) self:raw(u32(v)) end
function Asm:u64_num(v) self:raw(u64_from_number(v)) end

function Asm:label(name)
  self.labels[name] = self.len
end

-- Reserve a 32-bit relative displacement to a label (jmp/jcc and
-- RIP-relative LEA).
function Asm:patch_rel(label)
  local pos = self.len
  local parts = self.parts
  parts[#parts + 1] = "\0\0\0\0"
  self.len = pos + 4
  local n = self.npatch + 1
  self.npatch = n
  self.ppos[n] = pos
  self.ppart[n] = #parts
  self.pkind[n] = 0
  self.plabel[n] = label
end

-- Reserve a 32-bit RIP-relative displacement to a data-section offset.
function Asm:patch_data(off)
  local pos = self.len
  local parts = self.parts
  parts[#parts + 1] = "\0\0\0\0"
  self.len = pos + 4
  local n = self.npatch + 1
  self.npatch = n
  self.ppos[n] = pos
  self.ppart[n] = #parts
  self.pkind[n] = 1
  self.pdata[n] = off
end

local function modrm(mod, reg, rm)
  return mod * 64 + (reg % 8) * 8 + (rm % 8)
end

function Asm:rex_opt(w, r, x, b)
  local v = rex(w, r, x, b)
  if v ~= 0x40 then self:byte(v) end
end

function Asm:modrm_disp(reg, base, disp)
  local b = base % 8
  self:byte(modrm(2, reg, b))
  if b == 4 then self:byte(0x24) end
  self:u32(disp)
end

function Asm:mov_r64_m(reg, base, disp)
  self:raw(mov_r64_m_bytes(reg, base, disp))
end
function Asm:mov_r32_m(reg, base, disp)
  self:raw(mov_r32_m_bytes(reg, base, disp))
end
function Asm:mov_m64_r(base, disp, reg)
  self:raw(mov_m64_r_bytes(base, disp, reg))
end
function Asm:mov_m32_r(base, disp, reg)
  self:raw(mov_m32_r_bytes(base, disp, reg))
end
function Asm:mov_m32_imm(base, disp, imm)
  local rex_b = (base >= 8 and 0x41 or 0x40)
  local rm = base % 8
  local mod = 0x80 + rm
  local head = rex_b == 0x40 and char(0xC7, mod) or char(rex_b, 0xC7, mod)
  if rm == 4 then head = head .. char(0x24) end
  self:raw(head .. u32(disp) .. u32(imm))
end
function Asm:mov_m64_imm_bytes(base, disp, bytes8)
  self:rex_opt(true, false, false, base >= 8)
  self:byte(0xC7)
  self:modrm_disp(0, base, disp)
  error("mov_m64_imm_bytes: use register")
end
function Asm:mov_r64_imm64(reg, value)
  local bytes
  if type(value) == "string" then bytes = value
  else bytes = u64_from_number(value) end
  assert(#bytes == 8, "imm64 needs 8 bytes")
  self:raw(mov_r64_imm64_bytes(reg, bytes))
end
function Asm:mov_r32_imm32(reg, value)
  self:raw(mov_r32_imm32_bytes(reg, value))
end
function Asm:mov_r32_r(dst, src)
  self:raw(mov_r32_r_bytes(dst, src))
end
function Asm:mov_r64_r(dst, src)
  self:raw(mov_r64_r_bytes(dst, src))
end
function Asm:mov_m32_imm_ebp(disp, imm)
  self:mov_m32_imm(R.rbp, disp, imm)
end
function Asm:lea_r64_ebp(reg, disp)
  self:raw(lea_base_disp_bytes(reg, R.rbp, disp))
end
function Asm:lea_r64_base_disp(reg, base, disp)
  self:raw(lea_base_disp_bytes(reg, base, disp))
end
function Asm:lea_r64_rip_data(reg, dataoff)
  local rex_b = 0x48 + (reg >= 8 and 4 or 0)
  self:raw(char(rex_b, 0x8D, (reg % 8) * 8 + 5))
  self:patch_data(dataoff)
end
function Asm:lea_r64_rip_label(reg, label)
  local rex_b = 0x48 + (reg >= 8 and 4 or 0)
  self:raw(char(rex_b, 0x8D, (reg % 8) * 8 + 5))
  self:patch_rel(label)
end
function Asm:add_r64_imm(reg, imm)
  self:raw(add_r64_imm_bytes(reg, imm))
end
function Asm:add_r32_imm(reg, imm)
  local rex_b = 0x40 + (reg >= 8 and 1 or 0)
  local mod = 0xC0 + (reg % 8)
  local head = rex_b == 0x40 and char(0x81, mod) or char(rex_b, 0x81, mod)
  self:raw(head .. u32(imm))
end
function Asm:sub_r32_imm(reg, imm)
  local rex_b = 0x40 + (reg >= 8 and 1 or 0)
  local mod = 0xE8 + (reg % 8)
  local head = rex_b == 0x40 and char(0x81, mod) or char(rex_b, 0x81, mod)
  self:raw(head .. u32(imm))
end
function Asm:test_r32_r(a, b)
  local rex_b = 0x40 + (a >= 8 and 4 or 0) + (b >= 8 and 1 or 0)
  local mod = 0xC0 + (a % 8) * 8 + (b % 8)
  self:raw(rex_b == 0x40 and char(0x85, mod) or char(rex_b, 0x85, mod))
end
function Asm:xor_r32_r(a, b)
  local rex_b = 0x40 + (a >= 8 and 4 or 0) + (b >= 8 and 1 or 0)
  local mod = 0xC0 + (a % 8) * 8 + (b % 8)
  self:raw(rex_b == 0x40 and char(0x31, mod) or char(rex_b, 0x31, mod))
end
function Asm:call_helper(slot)
  self:raw(enc.call_helper(slot))
end
function Asm:jmp(label)
  self:raw("\xE9")
  self:patch_rel(label)
end
M.CC = { je = 0x84, jne = 0x85, jns = 0x89, jl = 0x8C, jge = 0x8D }
function Asm:jcc(cc, label)
  self:raw(char(0x0F, cc))
  self:patch_rel(label)
end
function Asm:push_rbp() self:raw("\x55") end
function Asm:mov_rbp_rsp() self:raw("\x48\x89\xE5") end
function Asm:leave() self:raw("\xC9") end
function Asm:ret() self:raw("\xC3") end
function Asm:sub_rsp_imm(imm)
  self:raw("\x48\x81\xEC")
  self:u32(imm)
end

-- Data section builder ------------------------------------------------
function Asm:data_align(n)
  local rem = self.datalen % n
  if rem ~= 0 then
    local pad = n - rem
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
  return self:data_u64_bytes(u64_from_number(v or 0))
end

function Asm:data_placeholder8()
  local off = self:data_align(8)
  self.data[#self.data + 1] = "\0\0\0\0\0\0\0\0"
  self.datalen = self.datalen + 8
  return off
end

-- Adds a fixup that runtime code applies to the data section after mapping.
-- kind: 0 data_base+arg, 1 code_base+arg, 2 program pointer.
function Asm:fixup(kind, dataoff, arg)
  self._fixups = self._fixups or {}
  self._fixups[#self._fixups + 1] = { kind = kind, off = dataoff, arg = arg or 0 }
end

function Asm:finalize()
  while self.len % 8 ~= 0 do self:raw("\0") end
  local data_start = self.len
  local parts = self.parts
  local ppos, ppart, pkind, plabel, pdata = self.ppos, self.ppart, self.pkind, self.plabel, self.pdata
  for i = 1, self.npatch do
    local pos = ppos[i]
    local val
    if pkind[i] == 0 then
      local target = self.labels[plabel[i]]
      if not target then error("undefined label " .. tostring(plabel[i])) end
      val = target - (pos + 4)
    else
      val = data_start + pdata[i] - (pos + 4)
    end
    parts[ppart[i]] = u32(val)
  end
  local code = table.concat(parts)
  local data = table.concat(self.data)
  return code, data, data_start
end

return M
