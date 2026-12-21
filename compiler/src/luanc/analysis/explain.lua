-- --explain report: what stayed dynamic, what needs the runtime, and what
-- blocks stricter modes.  Advisory only; it never changes the output.
local ir = require("luanc.ir.ir")
local types = require("luanc.analysis.types")

local M = {}

local DYNAMIC_LOADERS = { load = true, loadstring = true, dofile = true, loadfile = true }

local function count_ops(fn)
  local counts = {}
  local fail, gc = 0, 0
  local calls, dynamic_calls = 0, 0
  local dynamic_loaders = {}
  local specialized, unspecialized, reasons = 0, 0, {}
  for _, block in ipairs(fn.blocks) do
    for _, instr in ipairs(block.instrs) do
      counts[instr.op] = (counts[instr.op] or 0) + 1
      if ir.may_fail(instr.op) then fail = fail + 1 end
      if ir.may_gc(instr.op) then gc = gc + 1 end
      if instr.op == "CALL" or instr.op == "TAILCALL" then
        calls = calls + 1
        if instr.nargs == -1 or instr.nres == -1 then dynamic_calls = dynamic_calls + 1 end
      end
      if types.SPECIALIZABLE[instr.op] then
        local _, reason = types.classify(instr)
        if reason then
          unspecialized = unspecialized + 1
          reasons[reason] = (reasons[reason] or 0) + 1
        else
          specialized = specialized + 1
        end
      end
      if (instr.op == "GETFIELD" or instr.op == "SETFIELD") and instr.k then
        local c = fn.consts[instr.k]
        if c and c.kind == "str" and DYNAMIC_LOADERS[c.value] then
          dynamic_loaders[#dynamic_loaders + 1] = c.value
        end
      end
    end
  end
  return counts, fail, gc, calls, dynamic_calls, dynamic_loaders, specialized, unspecialized, reasons
end

function M.report(lowered)
  local lines = {}
  lines[#lines + 1] = "LuaNC --explain"
  lines[#lines + 1] = "source: " .. tostring(lowered.source)
  lines[#lines + 1] = "mode: " .. tostring(lowered.mode or "strict")
  local total_fail, total_gc = 0, 0
  local total_spec, total_unspec = 0, 0
  for _, fn in ipairs(lowered.functions) do
    local counts, fail, gc, calls, dynamic_calls, loaders, specialized, unspecialized, reasons = count_ops(fn)
    total_fail, total_gc = total_fail + fail, total_gc + gc
    total_spec, total_unspec = total_spec + specialized, total_unspec + unspecialized
    local typed, dynamic = 0, 0
    local bytype = {}
    for slot = 0, fn.nslots - 1 do
      local ty = (fn.slottypes or {})[slot]
      if ty and ty ~= "any" then
        typed = typed + 1
        bytype[ty] = (bytype[ty] or 0) + 1
      else
        dynamic = dynamic + 1
      end
    end
    local typesummary = {}
    local tkeys = {}
    for k in pairs(bytype) do tkeys[#tkeys + 1] = k end
    table.sort(tkeys)
    for _, k in ipairs(tkeys) do typesummary[#typesummary + 1] = k .. "=" .. bytype[k] end
    lines[#lines + 1] = string.format("F%d <%s>: slots=%d blocks=%d typed=%d dynamic=%d (%s)",
      fn.id, fn.is_main and "main" or "fn", fn.nslots, #fn.blocks, typed, dynamic,
      #typesummary > 0 and table.concat(typesummary, ",") or "none")
    local ops = {}
    local okeys = {}
    for k in pairs(counts) do okeys[#okeys + 1] = k end
    table.sort(okeys)
    for _, k in ipairs(okeys) do ops[#ops + 1] = k .. "x" .. counts[k] end
    lines[#lines + 1] = "  ops: " .. table.concat(ops, " ")
    lines[#lines + 1] = string.format("  may-fail=%d may-gc=%d", fail, gc)
    lines[#lines + 1] = string.format("  calls=%d dynamic-call-sites=%d", calls, dynamic_calls)
    local rs = {}
    local rkeys = {}
    for k in pairs(reasons) do rkeys[#rkeys + 1] = k end
    table.sort(rkeys)
    for _, k in ipairs(rkeys) do rs[#rs + 1] = k .. "=" .. reasons[k] end
    lines[#lines + 1] = string.format(
      "  specialization: specialized=%d unspecialized=%d (check pairs removed=%d)%s",
      specialized, unspecialized, specialized,
      #rs > 0 and (" [" .. table.concat(rs, ", ") .. "]") or "")
    if fn.optstats and (fn.optstats.cse > 0 or fn.optstats.copy > 0) then
      lines[#lines + 1] = string.format(
        "  -O2: common subexpressions=%d redundant copies=%d",
        fn.optstats.cse, fn.optstats.copy)
    end
    if #loaders > 0 then
      lines[#lines + 1] = "  strict-mode concerns: dynamic code loading via " ..
        table.concat(loaders, ", ")
    end
    if (fn.upvalues or {})[1] then
      local ups = {}
      for _, uv in ipairs(fn.upvalues) do ups[#ups + 1] = uv.name end
      lines[#lines + 1] = "  upvalues: " .. table.concat(ups, ",")
    end
  end
  lines[#lines + 1] = string.format("totals: functions=%d may-fail=%d may-gc=%d specialized=%d unspecialized=%d",
    #lowered.functions, total_fail, total_gc, total_spec, total_unspec)
  if lowered.optstats then
    lines[#lines + 1] = string.format("-O2 totals: common subexpressions=%d redundant copies=%d",
      lowered.optstats.cse, lowered.optstats.copy)
  end
  lines[#lines + 1] = "note: dynamic slots keep the tagged runtime representation;"
  lines[#lines + 1] = "      a dynamic slot is never assumed to have a type."
  lines[#lines + 1] = "note: specialized operations are emitted only when the dataflow"
  lines[#lines + 1] = "      analysis proves the operand types; everything else keeps its checks."
  return table.concat(lines, "\n")
end

return M
