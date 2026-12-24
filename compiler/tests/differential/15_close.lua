-- <close> variables: declaration, order, error unwinding, break/goto,
-- generic for, captured variables, non-closable values.

local function obj(name)
  return setmetatable({}, { __close = function(_, err)
    print("close " .. name, err == nil and "nil" or "err")
  end })
end

do
  local a <close> = obj("a")
  local b <close> = obj("b")
  print("body")
end

-- return expressions are evaluated before closing
local function ret()
  local x <close> = obj("ret")
  return (function() print("expr"); return 1 end)()
end
print("ret ->", ret())

-- error unwinding: __close sees the error object
local ok, err = pcall(function()
  local x <close> = obj("unwind")
  error("boom")
end)
print("pcall", ok, tostring(err):find("boom", 1, true) ~= nil)

-- a close error during unwinding replaces the error
local ok2, err2 = pcall(function()
  local x <close> = setmetatable({}, { __close = function() error("close-fail") end })
  error("original")
end)
print("replace", ok2, tostring(err2):find("close%-fail") ~= nil,
  tostring(err2):find("original", 1, true) ~= nil)

-- xpcall handler receives the final error
local ok3, msg = xpcall(function()
  local x <close> = setmetatable({}, { __close = function() error("close-fail") end })
  error("original")
end, function(e) return "handled:" .. (tostring(e):find("close%-fail") and "close" or "original") end)
print("xpcall", ok3, msg)

-- captured close variable
local function captured()
  local x <close> = obj("captured")
  local function f() return x end
  f()
  print("captured body")
end
captured()

-- break closes variables of the loop body
for i = 1, 3 do
  local x <close> = obj("break" .. i)
  if i == 2 then break end
end

-- goto out of scope
do
  do
    local x <close> = obj("goto")
    goto out
  end
  ::out::
  print("after goto")
end

-- generic for fourth value
do
  local iter = setmetatable({}, { __close = function() print("close iter") end })
  for k in function() return nil end, nil, nil, iter do end
  print("after for")
end

-- non-closable value errors at declaration
local ok4, err4 = pcall(function() local x <close> = 5 end)
print("nonclosable", ok4, tostring(err4):find("closable") ~= nil)

-- nil/false are accepted and never closed
do
  local x <close> = nil
  local y <close> = false
  print("nil close")
end

-- QA-011: a to-be-closed variable in a multi-assignment, fed by a call
do
  local function f()
    return 1, setmetatable({}, { __close = function() print("close multi") end }), 3
  end
  local w, y <close>, z = f()
  print("multi", w, z)
end

-- A <close> variable with no value is nil and closes nothing
do
  local x <close>
  print("no value", x)
end
-- debug.getinfo from a __close handler during unwinding reports a C frame
local seen
local function boom()
  local x <close> = setmetatable({}, { __close = function(_, err) seen = debug.getinfo(2) end })
  error(43)
end
print(pcall(boom), type(seen), seen and seen.what, seen and seen.name, seen and seen.namewhat)
local xseen
local function xboom()
  local x <close> = setmetatable({}, { __close = function() xseen = debug.getinfo(2) end })
  error(44)
end
print(xpcall(xboom, tostring), xseen and xseen.what, xseen and xseen.name, xseen and xseen.namewhat)
local wh
print(xpcall(function() error("x") end, function(e) wh = debug.getinfo(2) return e end),
  type(wh), wh and wh.what)
