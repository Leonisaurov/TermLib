-- Conservative IR optimizations (NC5, first increment).
--
-- Rules:
--   * constant folding only when the host double arithmetic is exact:
--     integer operands with |v| < 2^31, results within 2^53, no division;
--   * MOVE of a known constant becomes LOADK;
--   * NOT of a boolean/nil constant folds;
--   * comparisons of small integer constants fold;
--   * jump threading across JMP-only blocks.
-- No check is ever removed: folded values are exact by construction and
-- every other operation keeps its generic runtime path.

local M = {}

local function intern_int(fn, value)
  local text = string.format("%d", value)
  for i, c in ipairs(fn.consts) do
    if c.kind == "int" and c.text == text then return i end
  end
  fn.consts[#fn.consts + 1] = { kind = "int", text = text, value = value }
  return #fn.consts
end

local function intern_bool(fn, value)
  for i, c in ipairs(fn.consts) do
    if c.kind == "bool" and c.value == value then return i end
  end
  fn.consts[#fn.consts + 1] = { kind = "bool", value = value }
  return #fn.consts
end

local SAFE = 2 ^ 31

local function kill_defs(instr, const)
  local op = instr.op
  if instr.dst ~= nil and (op ~= "CALL" and op ~= "VARARG") then const[instr.dst] = nil end
  if op == "CALL" then
    local n = instr.nres
    if n == nil or n < 0 then n = 1 end
    for s = instr.base, instr.base + n - 1 do const[s] = nil end
  elseif op == "VARARG" then
    local n = instr.n
    if n == nil or n < 0 then n = 1 end
    for s = instr.dst, instr.dst + n - 1 do const[s] = nil end
  elseif op == "FORPREP" or op == "FORLOOP" then
    for s = instr.base, instr.base + 4 do const[s] = nil end
  elseif op == "SCRUB" then
    for s = instr.base, instr.base + instr.count - 1 do const[s] = nil end
  end
end

local function fold_block(fn, block)
  local const = {}
  local changed = false
  for _, instr in ipairs(block.instrs) do
    local op = instr.op
    if op == "LOADK" then
      const[instr.dst] = instr.k
    elseif op == "MOVE" then
      local k = const[instr.src]
      if k then
        instr.op = "LOADK"
        instr.k = k
        -- Keep the source register for debug names: the value is a
        -- constant, but the register it came from still names the local.
        instr.from = instr.src
        instr.src = nil
        const[instr.dst] = k
        changed = true
      else
        const[instr.dst] = nil
      end
    elseif op == "ADD" or op == "SUB" or op == "MUL" then
      local ka, kb = const[instr.a], const[instr.b]
      local folded = false
      if ka and kb then
        local ca, cb = fn.consts[ka], fn.consts[kb]
        if ca and cb and ca.kind == "int" and cb.kind == "int"
          and math.abs(ca.value) < SAFE and math.abs(cb.value) < SAFE then
          local v
          if op == "ADD" then v = ca.value + cb.value
          elseif op == "SUB" then v = ca.value - cb.value
          else v = ca.value * cb.value end
          if math.abs(v) <= 2 ^ 53 then
            local k = intern_int(fn, v)
            instr.op = "LOADK"
            instr.k = k
            instr.a = nil
            instr.b = nil
            const[instr.dst] = k
            folded = true
            changed = true
          end
        end
      end
      if not folded then const[instr.dst] = nil end
    elseif op == "NOT" then
      local k = const[instr.a]
      local c = k and fn.consts[k]
      if c and (c.kind == "bool" or c.kind == "nil") then
        local v = c.kind == "nil" and true or not c.value
        local nk = intern_bool(fn, v)
        instr.op = "LOADK"
        instr.k = nk
        instr.a = nil
        const[instr.dst] = nk
        changed = true
      else
        const[instr.dst] = nil
      end
    elseif op == "EQ" or op == "LT" or op == "LE" then
      local ka, kb = const[instr.a], const[instr.b]
      local ca, cb = ka and fn.consts[ka], kb and fn.consts[kb]
      local folded = false
      if ca and cb and ca.kind == "int" and cb.kind == "int"
        and math.abs(ca.value) < SAFE and math.abs(cb.value) < SAFE then
        local v
        if op == "EQ" then v = ca.value == cb.value
        elseif op == "LT" then v = ca.value < cb.value
        else v = ca.value <= cb.value end
        local nk = intern_bool(fn, v)
        instr.op = "LOADK"
        instr.k = nk
        instr.a = nil
        instr.b = nil
        const[instr.dst] = nk
        folded = true
        changed = true
      end
      if not folded then const[instr.dst] = nil end
    else
      kill_defs(instr, const)
    end
  end
  return changed
end

function M.jump_thread(fn)
  local changed = true
  local rounds = 0
  while changed and rounds < 100 do
    changed = false
    rounds = rounds + 1
    for _, b in ipairs(fn.blocks) do
      local last = b.instrs[#b.instrs]
      if last and last.op == "JMP" and last.target then
        local t = last.target
        local first = t.instrs[1]
        if first and first.op == "JMP" and first.target
          and first.target ~= last.target and first.target ~= b then
          last.target = first.target
          changed = true
        end
      end
    end
  end
end

function M.fold_function(fn)
  local changed = false
  for _, block in ipairs(fn.blocks) do
    if fold_block(fn, block) then changed = true end
  end
  M.jump_thread(fn)
  return changed
end

function M.run(lowered)
  for _, fn in ipairs(lowered.functions) do
    M.fold_function(fn)
  end
  return lowered
end

return M
