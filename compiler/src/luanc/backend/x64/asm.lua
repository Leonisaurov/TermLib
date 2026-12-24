-- Minimal x86-64 (System V, little endian) assembler for the LuaNC
-- direct native backend.  It only implements the instructions the IR
-- lowering emits: register/stack data movement, direct and conditional
-- jumps, RIP-relative data references and calls through the helper table.
--
-- Kept free of 5.4-only syntax so the compiler stays host-portable.

local M = {}

local char = string.char
local floor = math.floor

local R = {
  rax = 0, rcx = 1, rdx = 2, rbx = 3, rsp = 4, rbp = 5, rsi = 6, rdi = 7,
  r8 = 8, r9 = 9, r10 = 10, r11 = 11,
}
M.R = R

local function u32(v)
  v = v % 4294967296
  return char(v % 256, floor(v / 256) % 256, floor(v / 65536) % 256, floor(v / 16777216) % 256)
end
M.u32 = u32

local function u64_from_number(v)
  local lo = v % 4294967296
  local hi = floor(v / 4294967296) % 4294967296
  return u32(lo) .. u32(hi)
end

local Asm = {}
Asm.__index = Asm

function M.new()
  return setmetatable({ parts = {}, len = 0, labels = {}, patches = {}, data = {}, datalen = 0 }, Asm)
end

function Asm:raw(s)
  self.parts[#self.parts + 1] = s
  self.len = self.len + #s
end

function Asm:byte(b) self:raw(char(b % 256)) end

function Asm:u32(v) self:raw(u32(v)) end

function Asm:u64_num(v) self:raw(u64_from_number(v)) end

function Asm:label(name)
  self.labels[name] = self.len
end

-- Reserve a 32-bit relative displacement to a label (used by jmp/jcc and
-- RIP-relative LEA).  The final value is patched once all labels are known.
function Asm:patch_rel(label)
  local pos = self.len
  self.parts[#self.parts + 1] = "\0\0\0\0"
  self.len = pos + 4
  self.patches[#self.patches + 1] = {
    pos = pos, part = #self.parts, kind = "rel", label = label,
  }
end

-- Reserve a 32-bit RIP-relative displacement to a data-section offset.
function Asm:patch_data(off)
  local pos = self.len
  self.parts[#self.parts + 1] = "\0\0\0\0"
  self.len = pos + 4
  self.patches[#self.patches + 1] = {
    pos = pos, part = #self.parts, kind = "data", data = off,
  }
end

local function rex(w, r, x, b)
  return 0x40 + (w and 8 or 0) + (r and 4 or 0) + (x and 2 or 0) + (b and 1 or 0)
end

local function modrm(mod, reg, rm)
  return mod * 64 + (reg % 8) * 8 + (rm % 8)
end

function Asm:rex_opt(w, r, x, b)
  local v = rex(w, r, x, b)
  if v ~= 0x40 then self:byte(v) end
end

-- Memory operand [base + disp32].  Only bases without the SIB-required
-- rsp/r12 need no extra byte; both are handled for completeness.
function Asm:modrm_disp(reg, base, disp)
  local b = base % 8
  self:byte(modrm(2, reg, b))
  if b == 4 then self:byte(0x24) end
  self:u32(disp)
end

function Asm:mov_r64_m(reg, base, disp)
  local rex = 0x48 + (reg >= 8 and 4 or 0) + (base >= 8 and 1 or 0)
  local rm = base % 8
  local mod = 0x80 + (reg % 8) * 8 + rm
  if rm == 4 then
    self:raw(char(rex, 0x8B, mod, 0x24) .. u32(disp))
  else
    self:raw(char(rex, 0x8B, mod) .. u32(disp))
  end
end

function Asm:mov_r32_m(reg, base, disp)
  local rex = 0x40 + (reg >= 8 and 4 or 0) + (base >= 8 and 1 or 0)
  local rm = base % 8
  local mod = 0x80 + (reg % 8) * 8 + rm
  local head = rex == 0x40 and char(0x8B, mod) or char(rex, 0x8B, mod)
  if rm == 4 then head = head .. char(0x24) end
  self:raw(head .. u32(disp))
end

function Asm:mov_m64_r(base, disp, reg)
  local rex = 0x48 + (reg >= 8 and 4 or 0) + (base >= 8 and 1 or 0)
  local rm = base % 8
  local mod = 0x80 + (reg % 8) * 8 + rm
  if rm == 4 then
    self:raw(char(rex, 0x89, mod, 0x24) .. u32(disp))
  else
    self:raw(char(rex, 0x89, mod) .. u32(disp))
  end
end

function Asm:mov_m32_r(base, disp, reg)
  local rex = 0x40 + (reg >= 8 and 4 or 0) + (base >= 8 and 1 or 0)
  local rm = base % 8
  local mod = 0x80 + (reg % 8) * 8 + rm
  local head = rex == 0x40 and char(0x89, mod) or char(rex, 0x89, mod)
  if rm == 4 then head = head .. char(0x24) end
  self:raw(head .. u32(disp))
end

function Asm:mov_m32_imm(base, disp, imm)
  local rex = (base >= 8 and 0x41 or 0x40)
  local rm = base % 8
  local mod = 0x80 + rm
  local head = rex == 0x40 and char(0xC7, mod) or char(rex, 0xC7, mod)
  if rm == 4 then head = head .. char(0x24) end
  self:raw(head .. u32(disp) .. u32(imm))
end

function Asm:mov_m64_imm_bytes(base, disp, bytes8)
  self:rex_opt(true, false, false, base >= 8)
  self:byte(0xC7)
  self:modrm_disp(0, base, disp)
  -- C7 /0 with REX.W takes a sign-extended imm32 only.  For arbitrary
  -- 64-bit values the emitter uses a register or data slot; this helper is
  -- only for small signed immediates.
  error("mov_m64_imm_bytes: use register")
end

function Asm:mov_r64_imm64(reg, value)
  local bytes
  if type(value) == "string" then bytes = value
  else bytes = u64_from_number(value) end
  assert(#bytes == 8, "imm64 needs 8 bytes")
  local rex = 0x48 + (reg >= 8 and 1 or 0)
  self:raw(char(rex, 0xB8 + (reg % 8)) .. bytes)
end

function Asm:mov_r32_imm32(reg, value)
  local rex = 0x40 + (reg >= 8 and 1 or 0)
  local head = rex == 0x40 and char(0xB8 + (reg % 8)) or char(rex, 0xB8 + (reg % 8))
  self:raw(head .. u32(value))
end

function Asm:mov_r32_r(dst, src)
  local rex = 0x40 + (src >= 8 and 4 or 0) + (dst >= 8 and 1 or 0)
  local mod = 0xC0 + (src % 8) * 8 + (dst % 8)
  self:raw(rex == 0x40 and char(0x89, mod) or char(rex, 0x89, mod))
end

function Asm:mov_r64_r(dst, src)
  local rex = 0x48 + (src >= 8 and 4 or 0) + (dst >= 8 and 1 or 0)
  local mod = 0xC0 + (src % 8) * 8 + (dst % 8)
  self:raw(char(rex, 0x89, mod))
end

function Asm:mov_m32_imm_ebp(disp, imm)
  self:mov_m32_imm(R.rbp, disp, imm)
end

function Asm:lea_r64_ebp(reg, disp)
  local rex = 0x48 + (reg >= 8 and 4 or 0)
  local mod = 0x80 + (reg % 8) * 8 + 5
  self:raw(char(rex, 0x8D, mod) .. u32(disp))
end

function Asm:lea_r64_base_disp(reg, base, disp)
  local rex = 0x48 + (reg >= 8 and 4 or 0) + (base >= 8 and 1 or 0)
  local rm = base % 8
  local mod = 0x80 + (reg % 8) * 8 + rm
  if rm == 4 then
    self:raw(char(rex, 0x8D, mod, 0x24) .. u32(disp))
  else
    self:raw(char(rex, 0x8D, mod) .. u32(disp))
  end
end

function Asm:lea_r64_rip_data(reg, dataoff)
  local rex = 0x48 + (reg >= 8 and 4 or 0)
  self:raw(char(rex, 0x8D, (reg % 8) * 8 + 5))
  self:patch_data(dataoff)
end

function Asm:lea_r64_rip_label(reg, label)
  local rex = 0x48 + (reg >= 8 and 4 or 0)
  self:raw(char(rex, 0x8D, (reg % 8) * 8 + 5))
  self:patch_rel(label)
end

function Asm:add_r64_imm(reg, imm)
  local rex = 0x48 + (reg >= 8 and 1 or 0)
  self:raw(char(rex, 0x81, 0xC0 + (reg % 8)) .. u32(imm))
end

function Asm:add_r32_imm(reg, imm)
  local rex = 0x40 + (reg >= 8 and 1 or 0)
  local mod = 0xC0 + (reg % 8)
  local head = rex == 0x40 and char(0x81, mod) or char(rex, 0x81, mod)
  self:raw(head .. u32(imm))
end

function Asm:sub_r32_imm(reg, imm)
  local rex = 0x40 + (reg >= 8 and 1 or 0)
  local mod = 0xE8 + (reg % 8)
  local head = rex == 0x40 and char(0x81, mod) or char(rex, 0x81, mod)
  self:raw(head .. u32(imm))
end

function Asm:test_r32_r(a, b)
  local rex = 0x40 + (a >= 8 and 4 or 0) + (b >= 8 and 1 or 0)
  local mod = 0xC0 + (a % 8) * 8 + (b % 8)
  self:raw(rex == 0x40 and char(0x85, mod) or char(rex, 0x85, mod))
end

function Asm:xor_r32_r(a, b)
  local rex = 0x40 + (a >= 8 and 4 or 0) + (b >= 8 and 1 or 0)
  local mod = 0xC0 + (a % 8) * 8 + (b % 8)
  self:raw(rex == 0x40 and char(0x31, mod) or char(rex, 0x31, mod))
end

function Asm:call_helper(slot)
  -- call qword ptr [rip + disp32] through data offset 8*id
  self:raw("\xFF\x15")
  self:patch_data(slot)
end

function Asm:jmp(label)
  self:raw("\xE9")
  self:patch_rel(label)
end

-- Condition codes for 0F 8x rel32.
M.CC = { je = 0x84, jne = 0x85, jns = 0x89, jl = 0x8C, jge = 0x8D }
function Asm:jcc(cc, label)
  self:raw(char(0x0F, cc))
  self:patch_rel(label)
end

function Asm:push_rbp() self:raw("\x55") end
function Asm:mov_rbp_rsp() self:raw("\x48\x89\xE5") end
function Asm:leave() self:byte(0xC9) end
function Asm:ret() self:byte(0xC3) end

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
-- kind: "data" (write data_base+arg), "code" (code_base+arg), "prog".
function Asm:fixup(kind, dataoff, arg)
  self._fixups = self._fixups or {}
  self._fixups[#self._fixups + 1] = { kind = kind, off = dataoff, arg = arg or 0 }
end

-- Data bytes access/mutation is unnecessary: data is assembled as pieces
-- with placeholders and fixups; produce final data string below.
function Asm:finalize()
  -- Align the end of code to 8 bytes so the data section is pointer aligned.
  while self.len % 8 ~= 0 do self:raw("\0") end
  local data_start = self.len
  local parts = self.parts
  local patches = self.patches
  for _, p in ipairs(patches) do
    local val
    if p.kind == "rel" then
      local target = self.labels[p.label]
      if not target then error("undefined label " .. tostring(p.label)) end
      val = target - (p.pos + 4)
    else
      val = data_start + p.data - (p.pos + 4)
    end
    parts[p.part] = u32(val)
  end
  local code = table.concat(parts)
  local data = table.concat(self.data)
  return code, data, data_start
end

return M
