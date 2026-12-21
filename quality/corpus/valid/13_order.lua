-- Quality corpus: evaluation order of the reference implementation.
-- NOTE: the Lua manual does not promise an order for every construct; these
-- cases record the oracle's order, they are not all language guarantees.
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "table" then return "<table>" end
  return tostring(v)
end
local function C(tag, f)
  io.write("CASE ", tag, "\n")
  local r = table.pack(pcall(f))
  if not r[1] then
    if type(r[2]) == "string" then print("  ERROR <string>") else print("  ERROR " .. fmt(r[2])) end
    return
  end
  local parts = {}
  for i = 2, r.n do parts[#parts + 1] = fmt(r[i]) end
  print("  " .. table.concat(parts, "\t"))
end

C("function.args", function()
  local log = {}
  local function t(x) log[#log + 1] = x return x end
  local function f(a, b, c) return a .. b .. c end
  local r = f(t("a"), t("b"), t("c"))
  return r, table.concat(log)
end)
C("table.constructor", function()
  local log = {}
  local function t(x) log[#log + 1] = x return x end
  local _ = { t("1"), k = t("2"), t("3") }
  return table.concat(log)
end)
C("and.short.circuit", function()
  local n = 0
  local function f() n = n + 1 return true end
  local _ = false and f()
  local _ = true or f()
  local _ = nil and f()
  return n
end)
C("or.value", function()
  return 1 or error("never"), nil or 2, false or 3
end)
C("and.value", function()
  return 1 and 2, nil and 2, false and 2
end)
C("local.multi.eval", function()
  local log = {}
  local function t(x) log[#log + 1] = x return x end
  local a, b = t(1), t(2)
  return a, b, table.concat(log)
end)
C("assignment.eval.before.store", function()
  local t = { 1 }
  local i = 1
  t[i], i = 2, 2
  return t[1], t[2], i
end)
C("nested.call.order", function()
  local log = {}
  local function t(x) log[#log + 1] = x return x end
  local function outer(a, b) return a .. b end
  outer(t("L"), (function() t("M") return "N" end)())
  return table.concat(log)
end)
C("comparison.order", function()
  local log = {}
  local function t(x) log[#log + 1] = x return x end
  local _ = t(1) < t(2)
  return table.concat(log)
end)
