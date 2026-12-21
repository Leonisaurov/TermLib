-- Seeded generator of deterministic, terminating, type-correct Lua programs.
-- The PRNG is a plain LCG evaluated in doubles, so a seed produces the same
-- program on every host and Lua version (same approach as the product fuzzer,
-- independent implementation and much wider statement grammar).
local M = {}

function M.new(seed)
  local g = { seed = seed, state = (seed * 7919 + 104729) % 2147483647 }
  function g.next()
    g.state = (g.state * 1103515245 + 12345) % 2147483648
    return g.state
  end
  function g.rnd(n) if n <= 0 then return 1 end return g.next() % n + 1 end
  function g.pick(list) if #list == 0 then return nil end return list[g.rnd(#list)] end
  function g.chance(percent) return g.rnd(100) <= percent end
  return g
end

local NUMBER_LITERALS = {
  "0", "1", "2", "3", "5", "7", "-1", "-3", "10", "0.5", "1.5", "-0.0",
  "2^31", "1e10", "2^53", "math.maxinteger", "math.mininteger", "math.huge",
  "0.1", "255",
}
local STRING_LITERALS = {
  '""', '"a"', '"abc"', '"x y"', '"0"', '"10"', '"aa bb"', '"h\\195\\169"',
  '"\\0z"', '"A1b2"',
}
local TABLE_KEYS = { "k", "x", "name", "n" }

-- Prelude shared by every generated program: a deterministic renderer that
-- never prints addresses, hash order or platform NaN text.
M.PRELUDE = [[
local function R(x, seen, depth)
  local t = type(x)
  if t == "number" then
    if x ~= x then return "nan" end
    if x == math.huge then return "inf" end
    if x == -math.huge then return "-inf" end
    return tostring(x)
  elseif t == "string" then
    return "[" .. x:gsub("[%z\1-\31\\\"\128-\255]", function(c)
      return string.format("\\%03d", c:byte())
    end) .. "]"
  elseif t == "table" then
    seen = seen or {}
    if seen[x] then return "<cycle>" end
    if (depth or 0) > 2 then return "<deep>" end
    seen[x] = true
    local keys, out = {}, {}
    for k in pairs(x) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return R(a, {}, 3) < R(b, {}, 3) end)
    for i, k in ipairs(keys) do
      if i > 20 then out[#out + 1] = "..." break end
      out[#out + 1] = R(k, {}, 3) .. "=" .. R(x[k], seen, (depth or 0) + 1)
    end
    seen[x] = nil
    return "{" .. table.concat(out, ",") .. "}"
  elseif t == "function" then return "<function>"
  elseif t == "thread" then return "<thread>"
  else return tostring(x) end
end
local function P(name, v) print(name .. "=" .. R(v)) end
]]

function M.program(seed)
  local g = M.new(seed)
  local out = { M.PRELUDE }
  local scopes = { {} } -- stack of { {name=, type=} }
  local counters = {}

  local function scoped()
    local all = {}
    for _, scope in ipairs(scopes) do
      for _, v in ipairs(scope) do
        if not g.hidden or not g.hidden[v.name] then all[#all + 1] = v end
      end
    end
    return all
  end
  local function vars_of(kind)
    local list = {}
    for _, v in ipairs(scoped()) do
      if v.type == kind or kind == "any" then list[#list + 1] = v end
    end
    return list
  end
  local function fresh(prefix)
    counters[prefix] = (counters[prefix] or 0) + 1
    return prefix .. counters[prefix]
  end
  local function declare(kind, init)
    local name = fresh(kind == "num" and "n" or kind == "str" and "s" or kind == "tab" and "t" or "b")
    out[#out + 1] = string.format("local %s = %s", name, init)
    table.insert(scopes[#scopes], { name = name, type = kind })
    return name
  end
  local function emit(line) out[#out + 1] = line end

  local function numexpr(depth)
    local candidates = vars_of("num")
    if depth <= 0 or g.chance(35) then
      if #candidates > 0 and g.chance(50) then return g.pick(candidates).name end
      return g.pick(NUMBER_LITERALS)
    end
    local a, b = numexpr(depth - 1), numexpr(depth - 1)
    local op = g.pick({ "+", "-", "*", "//", "%", "&", "|", "~", "<<", ">>" })
    if op == "//" or op == "%" then b = "(math.abs(" .. b .. ") + 1)" end
    if op == "&" or op == "|" or op == "~" then
      a = "(math.tointeger(" .. a .. ") or 0)"
      b = "(math.tointeger(" .. b .. ") or 0)"
    end
    if op == "<<" or op == ">>" then
      a = "(math.tointeger(" .. a .. ") or 0)"
      b = "((math.tointeger(" .. b .. ") or 0) & 7)"
    end
    return "(" .. a .. " " .. op .. " " .. b .. ")"
  end
  local function strexpr(depth)
    local candidates = vars_of("str")
    if depth <= 0 or g.chance(40) then
      if #candidates > 0 and g.chance(50) then return g.pick(candidates).name end
      return g.pick(STRING_LITERALS)
    end
    local s = strexpr(depth - 1)
    local choice = g.rnd(6)
    if choice == 1 then return "(" .. s .. " .. " .. strexpr(depth - 1) .. ")"
    elseif choice == 2 then return "(" .. s .. "):rep(2)"
    elseif choice == 3 then return "string.sub(" .. s .. ", 2, -1)"
    elseif choice == 4 then return "string.upper(" .. s .. ")"
    elseif choice == 5 then return "tostring(" .. numexpr(depth - 1) .. ")"
    else return "string.format(\"%d\", math.tointeger(" .. numexpr(depth - 1) .. ") or 0)"
    end
  end
  local function condexpr()
    local a, b = numexpr(1), numexpr(1)
    local choice = g.rnd(5)
    if choice == 1 then return "(" .. a .. " < " .. b .. ")"
    elseif choice == 2 then return "(" .. a .. " == " .. b .. ")"
    elseif choice == 3 then return "(" .. strexpr(1) .. " ~= \"\")"
    elseif choice == 4 then return "(((math.tointeger(" .. a .. ") or 0) & 1) == 0)"
    else return "((" .. a .. " < " .. b .. ") and (" .. b .. " < " .. a .. "))"
    end
  end
  local function statement(depth)
    local what = g.rnd(depth > 1 and 9 or 14)
    if what == 1 or what == 2 then
      if g.chance(60) then declare("num", numexpr(2))
      else
        local vs = vars_of("num")
        if #vs > 0 then emit(g.pick(vs).name .. " = " .. numexpr(2)) else declare("num", numexpr(2)) end
      end
    elseif what == 3 then
      declare("str", strexpr(2))
    elseif what == 4 then
      local fields = {}
      for i = 1, g.rnd(3) do fields[#fields + 1] = numexpr(1) end
      for i = 1, g.rnd(2) do fields[#fields + 1] = g.pick(TABLE_KEYS) .. " = " .. strexpr(1) end
      declare("tab", "{ " .. table.concat(fields, ", ") .. " }")
    elseif what == 5 then
      emit("if " .. condexpr() .. " then")
      table.insert(scopes, {})
      for _ = 1, g.rnd(2) do statement(depth + 1) end
      table.remove(scopes)
      emit("else")
      table.insert(scopes, {})
      for _ = 1, g.rnd(2) do statement(depth + 1) end
      table.remove(scopes)
      emit("end")
    elseif what == 6 then
      local i = fresh("i")
      emit("for " .. i .. " = 1, " .. g.rnd(4) .. " do")
      table.insert(scopes, { { name = i, type = "num" } })
      for _ = 1, g.rnd(2) do statement(depth + 1) end
      table.remove(scopes)
      emit("end")
    elseif what == 7 then
      local c = declare("num", tostring(g.rnd(4)))
      emit("while " .. c .. " > 0 do")
      emit(c .. " = " .. c .. " - 1")
      g.hidden = g.hidden or {}
      g.hidden[c] = true
      table.insert(scopes, {})
      statement(depth + 1)
      table.remove(scopes)
      g.hidden[c] = nil
      emit("end")
    elseif what == 8 then
      local f = fresh("f")
      emit("local function " .. f .. "(a, b) if a < b then return a + b, a else return b, b - a end end")
      local r1, r2 = fresh("r"), fresh("r")
      emit(string.format("local %s, %s = %s(%s, %s)", r1, r2, f, numexpr(1), numexpr(1)))
      table.insert(scopes[#scopes], { name = r1, type = "num" })
      table.insert(scopes[#scopes], { name = r2, type = "num" })
    elseif what == 9 then
      local ok, v = fresh("ok"), fresh("v")
      emit(string.format("local %s, %s = pcall(function() return %s // (%s %% 3) end)",
        ok, v, numexpr(1), numexpr(1)))
      emit(string.format("if not %s then %s = 0 end", ok, v))
      table.insert(scopes[#scopes], { name = v, type = "num" })
    elseif what == 10 then
      local t = g.pick(vars_of("tab"))
      if t then
        emit(t.name .. "[#" .. t.name .. " + 1] = " .. numexpr(1))
        emit("P(\"" .. t.name .. "\", #" .. t.name .. ")")
      else declare("tab", "{ 1, 2, 3 }") end
    elseif what == 11 then
      local s = g.pick(vars_of("str"))
      if s then emit(s.name .. " = " .. s.name .. " .. " .. strexpr(1))
      else declare("str", strexpr(1)) end
    elseif what == 12 then
      local n = g.pick(vars_of("num"))
      if n then emit(n.name .. " = #" .. strexpr(1) .. " + math.floor(" .. n.name .. " / 3)")
      else declare("num", numexpr(1)) end
    elseif what == 13 then
      local co = fresh("co")
      emit(string.format("local %s = coroutine.wrap(function(a) a = a + 1; coroutine.yield(a); return a * 2 end)", co))
      local r = fresh("r")
      emit(string.format("local %s = %s(%s)", r, co, numexpr(1)))
      table.insert(scopes[#scopes], { name = r, type = "num" })
    else
      local f = fresh("g")
      emit("local " .. f .. " = function(x) return x * 2 end")
      local r = fresh("r")
      emit("local " .. r .. " = " .. f .. "(" .. numexpr(1) .. ")")
      table.insert(scopes[#scopes], { name = r, type = "num" })
    end
  end

  for _ = 1, 8 + g.rnd(10) do statement(1) end
  for _, v in ipairs(scoped()) do
    if v.type == "num" or v.type == "str" or v.type == "tab" then
      out[#out + 1] = string.format("P(%q, %s)", v.name, v.name)
    end
  end
  return table.concat(out, "\n") .. "\n"
end

-- Deliberately broken / adversarial source derived from a valid program or
-- from raw bytes, for frontend hardening (never executed).
function M.invalid(seed)
  local g = M.new(seed)
  local base = M.program(seed)
  local lines = {}
  for line in base:gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  local mutation = g.rnd(10)
  local function join() return table.concat(lines, "\n") end
  if mutation == 1 then
    local cut = g.rnd(#base)
    return base:sub(1, cut)
  elseif mutation == 2 then
    lines[g.rnd(#lines)] = ""
    return join()
  elseif mutation == 3 then
    local i = g.rnd(#lines)
    lines[i] = lines[i]:gsub("%a+", g.pick({ "end", "then", "function", "local", "<close>", "...", "::" }))
    return join()
  elseif mutation == 4 then
    return join() .. "\n" .. g.pick({ ")", "end", "]]", "```", "local x <const>", "@@@", "\0\255" })
  elseif mutation == 5 then
    return ("("):rep(g.rnd(400) + 50) .. "1" .. (")"):rep(g.rnd(400) + 50)
  elseif mutation == 6 then
    return ("do "):rep(g.rnd(300) + 150) .. "end"
  elseif mutation == 7 then
    return g.pick({ "0x", "1..2", "0x1p", "1e", "1e+", ".e1", "\\u{110000}", "\"\\q\"",
      "[[unterminated", "--[[ unterminated", "\"a\nb\"", "local a <bad> = 1" })
  elseif mutation == 8 then
    local bytes = {}
    for _ = 1, 60 do bytes[#bytes + 1] = string.char(g.rnd(256) - 1) end
    return table.concat(bytes)
  elseif mutation == 9 then
    local i = g.rnd(#lines)
    lines[i] = lines[i] .. " " .. lines[math.min(i + 1, #lines)]
    return join()
  else
    return join() .. "\n" .. (("local x%d = 1 "):format(g.rnd(1000))):rep(200)
  end
end

return M
