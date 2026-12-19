-- Minimal test harness shared by every LuaNC test file.
local H = {}

local tests = {}
local current = nil

function H.test(name, fn)
  tests[#tests + 1] = { name = name, fn = fn }
end

local function render(v)
  if type(v) == "string" then return string.format("%q", v) end
  return tostring(v)
end

function H.eq(got, want, what)
  if got ~= want then
    error(string.format("%s: expected %s, got %s", what or "value", render(want), render(got)), 2)
  end
end

function H.same(got, want, what)
  local function deep(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    local ka, kb = 0, 0
    for _ in pairs(a) do ka = ka + 1 end
    for _ in pairs(b) do kb = kb + 1 end
    if ka ~= kb then return false end
    for k, v in pairs(a) do
      if not deep(v, b[k]) then return false end
    end
    return true
  end
  if not deep(got, want) then
    error(string.format("%s: tables differ (got %s)", what or "value", tostring(got)), 2)
  end
end

function H.ok(cond, what)
  if not cond then error((what or "condition") .. ": expected truthy value", 2) end
end

-- Checks that fn raises, and that the message matches `pattern` (plain
-- substring when it is not a valid pattern is not attempted: pass a Lua
-- pattern).
function H.fails(fn, pattern, what)
  local ok, err = pcall(fn)
  if ok then error((what or "call") .. ": expected an error, but it succeeded", 2) end
  local msg = tostring(err)
  if pattern and not msg:find(pattern) then
    error(string.format("%s: error %q does not match %q", what or "call", msg, pattern), 2)
  end
  return msg
end

function H.run_all(filter)
  local passed, failed = 0, 0
  local failures = {}
  for _, t in ipairs(tests) do
    if not filter or t.name:find(filter, 1, true) then
      current = t.name
      local ok, err = pcall(t.fn)
      if ok then
        passed = passed + 1
      else
        failed = failed + 1
        failures[#failures + 1] = { name = t.name, err = tostring(err) }
      end
    end
  end
  for _, f in ipairs(failures) do
    io.stderr:write("FAIL " .. f.name .. "\n  " .. f.err .. "\n")
  end
  io.write(string.format("%d passed, %d failed\n", passed, failed))
  return failed == 0
end

return H
