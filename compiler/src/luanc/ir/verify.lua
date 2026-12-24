-- Structural verifier for the LuaNC IR.
--
-- Every IR consumer runs this before code generation.  It checks slot
-- bounds, constant and function references, jump targets, block
-- terminators/fallthrough and call-window bounds.  Errors abort the
-- compilation; unreachable blocks are reported as warnings.

local ir = require("luanc.ir.ir")
local diagnostics = require("luanc.frontend.diagnostics")

local M = {}

local SLOT_FIELDS = {
  "dst", "a", "b", "c", "src", "obj", "key", "table", "value", "cond", "cell", "slot",
}
local SLOT_SET = {}
for _, f in ipairs(SLOT_FIELDS) do SLOT_SET[f] = true end
local NSLOT_FIELDS = #SLOT_FIELDS
local OP_FIELDS = {
  MOVE = { "dst", "src" },
  LOADK = { "dst" }, LOADNIL = { "dst" }, NEWTABLE = { "dst" },
  GETTABLE = { "dst", "obj", "key" }, SETTABLE = { "table", "key", "value" },
  GETFIELD = { "dst", "obj" }, SETFIELD = { "obj", "src" },
  SETLIST = { "table" }, GETUPVAL = { "dst" }, SETUPVAL = { "src" },
  NEWCELL = { "dst", "src" }, GETCELL = { "dst", "cell" },
  SETCELL = { "cell", "src" }, CLOSURE = { "dst" },
  ADD = { "dst", "a", "b" }, SUB = { "dst", "a", "b" },
  MUL = { "dst", "a", "b" }, DIV = { "dst", "a", "b" },
  IDIV = { "dst", "a", "b" }, MOD = { "dst", "a", "b" },
  POW = { "dst", "a", "b" }, BAND = { "dst", "a", "b" },
  BOR = { "dst", "a", "b" }, BXOR = { "dst", "a", "b" },
  SHL = { "dst", "a", "b" }, SHR = { "dst", "a", "b" },
  CONCAT = { "dst", "a", "b" },
  UNM = { "dst", "a" }, BNOT = { "dst", "a" }, LEN = { "dst", "a" },
  NOT = { "dst", "a" },
  EQ = { "dst", "a", "b" }, LT = { "dst", "a", "b" }, LE = { "dst", "a", "b" },
  JMPIF = { "cond" }, JMPIFNOT = { "cond" },
  CALL = {}, TAILCALL = {}, RETURN = {}, VARARG = { "dst" },
  FORPREP = {}, FORLOOP = {}, TBC = { "slot" }, CLOSE = {},
  SCRUB = {}, SCRUBCELL = { "slot" },
}
local OPS = ir.OPS
local TERM, BRANCH = {}, {}
for k, v in pairs(OPS) do
  TERM[k] = v.term == true
  BRANCH[k] = v.branch == true
end

local function check_block_ref(errors, fn, target, what, instr, blockset)
  if target == nil then
    errors[#errors + 1] = string.format("fn %d: %s has no target (line %s)", fn.id, what, tostring(instr.line))
  elseif type(target) ~= "table" or not target.id then
    errors[#errors + 1] = string.format("fn %d: %s target is not a block", fn.id, what)
  elseif not blockset[target] then
    errors[#errors + 1] = string.format("fn %d: %s targets unknown block %s", fn.id, what, tostring(target.id))
  end
end

function M.check(fn)
  local errors, warnings = {}, {}
  if fn.nslots <= 0 or fn.nslots > ir.MAX_SLOTS then
    errors[#errors + 1] = string.format("fn %d: invalid slot count %d", fn.id, fn.nslots)
  end
  if #fn.upvalues > 255 then
    errors[#errors + 1] = string.format("fn %d: too many upvalues", fn.id)
  end
  for i, uv in ipairs(fn.upvalues) do
    if uv.from_local then
      if type(uv.from_local) ~= "number" or uv.from_local < 0 then
        errors[#errors + 1] = string.format("fn %d: upvalue %d from invalid slot %s", fn.id, i, tostring(uv.from_local))
      end
    elseif uv.from_upvalue then
      if uv.from_upvalue < 1 then
        errors[#errors + 1] = string.format("fn %d: upvalue %d from invalid parent upvalue %d", fn.id, i, uv.from_upvalue)
      end
    else
      errors[#errors + 1] = string.format("fn %d: upvalue %d has no source", fn.id, i)
    end
  end

  local function slot_ok(v)
    return type(v) == "number" and v >= 0 and v < fn.nslots
  end
  local blockset = {}
  for _, b in ipairs(fn.blocks) do blockset[b] = true end

  for _, block in ipairs(fn.blocks) do
    local ninstr = #block.instrs
    for idx, instr in ipairs(block.instrs) do
      local op = instr.op
      if not OPS[op] then
        errors[#errors + 1] = string.format("fn %d B%d: unknown opcode %s", fn.id, block.id, tostring(op))
      end
      local flist = OP_FIELDS[op]
      if flist then
        local nslots = fn.nslots
        for fi = 1, #flist do
          local field = flist[fi]
          local v = instr[field]
          if v ~= nil and (type(v) ~= "number" or v < 0 or v >= nslots) then
            errors[#errors + 1] = string.format("fn %d B%d: %s.%s = %s out of range (nslots=%d)",
              fn.id, block.id, tostring(op), field, tostring(v), nslots)
          end
        end
      else
        for fi = 1, NSLOT_FIELDS do
          local field = SLOT_FIELDS[fi]
          local v = instr[field]
          if v ~= nil and not slot_ok(v) then
            errors[#errors + 1] = string.format("fn %d B%d: %s.%s = %s out of range (nslots=%d)",
              fn.id, block.id, tostring(op), field, tostring(v), fn.nslots)
          end
        end
      end
      if instr.base ~= nil then
        if not slot_ok(instr.base) then
          errors[#errors + 1] = string.format("fn %d B%d: %s.base out of range", fn.id, block.id, op)
        elseif op == "CALL" then
          if instr.nargs and instr.nargs >= 0 and instr.base + instr.nargs >= fn.nslots then
            errors[#errors + 1] = string.format("fn %d B%d: CALL args exceed slots", fn.id, block.id)
          end
          if instr.nres and instr.nres >= 0 and instr.base + instr.nres > fn.nslots then
            errors[#errors + 1] = string.format("fn %d B%d: CALL results exceed slots", fn.id, block.id)
          end
        elseif op == "TAILCALL" then
          if instr.nargs and instr.nargs >= 0 and instr.base + instr.nargs >= fn.nslots then
            errors[#errors + 1] = string.format("fn %d B%d: TAILCALL args exceed slots", fn.id, block.id)
          end
        elseif op == "RETURN" then
          if instr.n and instr.n >= 0 and instr.base + instr.n > fn.nslots then
            errors[#errors + 1] = string.format("fn %d B%d: RETURN values exceed slots", fn.id, block.id)
          end
        elseif op == "FORPREP" or op == "FORLOOP" then
          if instr.base + 4 >= fn.nslots then
            errors[#errors + 1] = string.format("fn %d B%d: %s needs 5 slots", fn.id, block.id, op)
          end
        elseif op == "SETLIST" then
          if instr.count and instr.count >= 0 and instr.base + instr.count > fn.nslots then
            errors[#errors + 1] = string.format("fn %d B%d: SETLIST values exceed slots", fn.id, block.id)
          end
        end
      end
      if op == "VARARG" then
        if instr.n and instr.n >= 0 and instr.dst + instr.n > fn.nslots then
          errors[#errors + 1] = string.format("fn %d B%d: VARARG results exceed slots", fn.id, block.id)
        end
      end
      if op == "LOADK" then
        if type(instr.k) ~= "number" or instr.k < 1 or instr.k > #fn.consts then
          errors[#errors + 1] = string.format("fn %d B%d: LOADK bad constant index", fn.id, block.id)
        end
      end
      if op == "CLOSURE" then
        if type(instr.fid) ~= "number" or instr.fid < 0 then
          errors[#errors + 1] = string.format("fn %d B%d: CLOSURE bad function id", fn.id, block.id)
        end
      end
      if instr.target ~= nil or op == "JMP" or BRANCH[op] then
        check_block_ref(errors, fn, instr.target, op .. " target", instr, blockset)
      end
      if idx == ninstr and TERM[op] then
        if block.next then
          errors[#errors + 1] = string.format("fn %d B%d: terminator %s but block has fallthrough", fn.id, block.id, op)
        end
      end
      if idx < ninstr and TERM[op] then
        errors[#errors + 1] = string.format("fn %d B%d: instruction after terminator", fn.id, block.id)
      end
    end
    if ninstr == 0 then
      errors[#errors + 1] = string.format("fn %d B%d: empty block", fn.id, block.id)
    else
      local last = block.instrs[ninstr]
      if not ir.is_terminator(last.op) and not block.next then
        errors[#errors + 1] = string.format("fn %d B%d: block ends without terminator or fallthrough", fn.id, block.id)
      end
    end
    if block.next then
      check_block_ref(errors, fn, block.next, "fallthrough", block, blockset)
      if block.next == block then
        errors[#errors + 1] = string.format("fn %d B%d: self fallthrough", fn.id, block.id)
      end
    end
  end

  -- Reachability from the entry block.
  if #fn.blocks > 0 then
    local seen = {}
    local stack, top = { fn.blocks[1] }, 1
    while top > 0 do
      local b = stack[top]
      stack[top] = nil
      top = top - 1
      if not seen[b] then
        seen[b] = true
        for _, instr in ipairs(b.instrs) do
          if instr.target then top = top + 1; stack[top] = instr.target end
        end
        if b.next then top = top + 1; stack[top] = b.next end
      end
    end
    for _, b in ipairs(fn.blocks) do
      if not seen[b] then
        warnings[#warnings + 1] = string.format("fn %d B%d is unreachable", fn.id, b.id)
      end
    end
  end

  return errors, warnings
end

function M.verify_all(lowered)
  local all_errors, all_warnings = {}, {}
  local byid = {}
  for _, fn in ipairs(lowered.functions) do byid[fn.id] = fn end
  for _, fn in ipairs(lowered.functions) do
    local errors, warnings = M.check(fn)
    for _, e in ipairs(errors) do all_errors[#all_errors + 1] = e end
    for _, w in ipairs(warnings) do all_warnings[#all_warnings + 1] = w end
    if fn.parent ~= nil then
      local parent = byid[fn.parent]
      if not parent then
        all_errors[#all_errors + 1] = string.format("fn %d: unknown parent %d", fn.id, fn.parent)
      else
        for i, uv in ipairs(fn.upvalues) do
          if uv.from_upvalue and (uv.from_upvalue < 1 or uv.from_upvalue > #parent.upvalues) then
            all_errors[#all_errors + 1] = string.format("fn %d: upvalue %d references parent upvalue %d of %d",
              fn.id, i, uv.from_upvalue, #parent.upvalues)
          elseif uv.from_local and (uv.from_local < 0 or uv.from_local >= parent.nslots) then
            all_errors[#all_errors + 1] = string.format("fn %d: upvalue %d references parent slot %d of %d",
              fn.id, i, uv.from_local, parent.nslots)
          elseif uv.from_local and not parent.has_cells then
            all_errors[#all_errors + 1] = string.format("fn %d: upvalue %d captures a cell but parent has none", fn.id, i)
          end
        end
      end
    elseif #fn.upvalues > 0 and fn.id ~= 0 then
      all_errors[#all_errors + 1] = string.format("fn %d: upvalues without a parent", fn.id)
    end
    for _, block in ipairs(fn.blocks) do
      for _, instr in ipairs(block.instrs) do
        if instr.op == "CLOSURE" and not byid[instr.fid] then
          all_errors[#all_errors + 1] = string.format("fn %d: CLOSURE references unknown function %d", fn.id, instr.fid)
        end
      end
    end
  end
  if #all_errors > 0 then
    diagnostics.raise("internal", lowered.source, nil, nil,
      "IR verification failed:\n  " .. table.concat(all_errors, "\n  "))
  end
  return all_warnings
end

return M
