-- Quality corpus: goto/labels and to-be-closed variables.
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

C("continue.pattern", function()
  local out = {}
  for i = 1, 5 do
    if i % 2 == 0 then goto continue end
    out[#out + 1] = i
    ::continue::
  end
  return table.concat(out, ",")
end)
C("backward.goto", function()
  local n = 0
  ::again::
  n = n + 1
  if n < 3 then goto again end
  return n
end)
C("goto.out.of.loops", function()
  local n = 0
  for i = 1, 3 do
    for j = 1, 3 do
      n = n + 1
      if i * j == 4 then goto done end
    end
  end
  ::done::
  return n
end)
C("label.end.block", function()
  do goto skip end
  ::skip::
  return "skipped"
end)
C("goto.close.break", function()
  local log = {}
  for i = 1, 3 do
    local x <close> = setmetatable({}, { __close = function() log[#log + 1] = "c" .. i end })
    if i == 2 then break end
  end
  return table.concat(log, ",")
end)
C("goto.close.goto", function()
  local log = {}
  do
    local a <close> = setmetatable({}, { __close = function() log[#log + 1] = "a" end })
    goto out
  end
  ::out::
  return table.concat(log, ",")
end)
C("close.return.order", function()
  local log = {}
  local function f()
    local x <close> = setmetatable({}, { __close = function() log[#log + 1] = "close" end })
    log[#log + 1] = "value"
    return "ret"
  end
  local r = f()
  return r, table.concat(log, ",")
end)
C("close.error.in.goto", function()
  local log = {}
  local ok, err = pcall(function()
    do
      local a <close> = setmetatable({}, { __close = function() log[#log + 1] = "a"; error("close-err", 0) end })
      goto out
    end
    ::out::
  end)
  return ok, err, table.concat(log, ",")
end)
C("close.multiple.reverse", function()
  local log = {}
  do
    local a <close> = setmetatable({}, { __close = function() log[#log + 1] = "a" end })
    local b <close> = setmetatable({}, { __close = function() log[#log + 1] = "b" end })
    local c <close> = setmetatable({}, { __close = function() log[#log + 1] = "c" end })
  end
  return table.concat(log, ",")
end)
C("close.per.iteration", function()
  local count = 0
  for i = 1, 3 do
    local x <close> = setmetatable({}, { __close = function() count = count + 1 end })
  end
  return count
end)
C("goto.into.scope.invalid", function()
  -- compile-time error: kept here as runtime pcall cannot catch it; see
  -- corpus/invalid/ instead. This case only checks the valid counterpart.
  local x = 1
  do goto ok end
  ::ok::
  return x
end)
C("break.repeat", function()
  local n = 0
  repeat n = n + 1 until n >= 5
  repeat n = n + 1 if n > 8 then break end until false
  return n
end)
C("nested.labels.same.name", function()
  local r = 0
  do ::l:: r = r + 1 end
  do ::l:: r = r + 10 end
  return r
end)
C("goto.first.statement", function()
  local function f(x)
    local r
    if x then goto body end
    r = "else"; goto done
    ::body:: r = "body"
    ::done:: return r
  end
  return f(true), f(false)
end)
