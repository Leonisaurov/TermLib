-- Human-readable IR dumps (--emit=ir / --dump-ir).
local M = {}

local FIELD_ORDER = {
  "dst", "a", "b", "c", "base", "nargs", "nres", "n", "k", "index", "cell",
  "src", "obj", "key", "table", "value", "start", "count", "slot", "fid",
}

local function render_operand(instr, field, fn)
  local v = instr[field]
  if field == "k" then
    local const = fn.consts[v]
    local preview
    if const then
      if const.kind == "str" then
        preview = string.format("%q", const.value)
      elseif const.kind == "int" or const.kind == "num" then
        preview = const.text
      else
        preview = tostring(const.value)
      end
    else
      preview = "?"
    end
    return string.format("K%d(%s)", v, preview)
  end
  if field == "fid" then return "F" .. tostring(v) end
  return tostring(v)
end

function M.dump_function(fn)
  local out = {}
  local title = fn.name and (" <" .. fn.name .. ">") or ""
  out[#out + 1] = string.format("== function F%d%s  params=%d vararg=%s slots=%d upvalues=%d",
    fn.id, title, fn.params, tostring(fn.is_vararg), fn.nslots, #fn.upvalues)
  for i, uv in ipairs(fn.upvalues) do
    local from = uv.from_local and ("local slot " .. uv.from_local) or ("parent upvalue " .. tostring(uv.from_upvalue))
    out[#out + 1] = string.format("   upvalue %d: %s <- %s", i, uv.name or "?", from)
  end
  for _, block in ipairs(fn.blocks) do
    local header = string.format("B%d:", block.id)
    if block.next then header = header .. "  (fallthrough B" .. block.next.id .. ")" end
    out[#out + 1] = header
    for _, instr in ipairs(block.instrs) do
      local parts = { instr.op }
      for _, field in ipairs(FIELD_ORDER) do
        if instr[field] ~= nil then
          parts[#parts + 1] = field .. "=" .. render_operand(instr, field, fn)
        end
      end
      if instr.target then parts[#parts + 1] = "-> B" .. instr.target.id end
      if instr.line then parts[#parts + 1] = "; line " .. instr.line end
      out[#out + 1] = "  " .. table.concat(parts, " ")
    end
  end
  return table.concat(out, "\n")
end

function M.dump(lowered)
  local out = {}
  out[#out + 1] = "; source: " .. tostring(lowered.source)
  for _, fn in ipairs(lowered.functions) do
    out[#out + 1] = M.dump_function(fn)
  end
  return table.concat(out, "\n")
end

return M
