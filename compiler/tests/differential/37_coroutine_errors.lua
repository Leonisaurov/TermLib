-- Coroutine error objects: identity and type across resume, wrap and close.
-- QA-003 was "coroutine.wrap loses the error object now and then"; this
-- stress keeps every check deterministic (only counters are printed), so a
-- lost or replaced object shows up as a nonzero counter in the differential
-- output, under any GC setting the harness applies.

local sentinel = setmetatable({ name = "sentinel" },
  { __tostring = function () return "sentinel" end })

local kinds = { "table", "string", "number", "nil", "false" }

local function raiser(kind, before)
  return function (...)
    for i = 1, before do coroutine.yield(i, ...) end
    if kind == "table" then error(sentinel, 0)
    elseif kind == "string" then error("boom", 0)
    elseif kind == "number" then error(42, 0)
    elseif kind == "nil" then error(nil, 0)
    else error(false, 0) end
  end
end

-- 0 when the object arrived unchanged, 1 otherwise
local function mismatch(kind, ok, got)
  if ok then return 1 end
  if kind == "table" then return rawequal(got, sentinel) and 0 or 1
  elseif kind == "string" then return got == "boom" and 0 or 1
  elseif kind == "number" then return got == 42 and 0 or 1
  elseif kind == "nil" then return got == nil and 0 or 1
  else return got == false and 0 or 1 end
end

local lost = {}
local function bump(k) lost[k] = (lost[k] or 0) + 1 end

for round = 1, 40 do
  for _, kind in ipairs(kinds) do
    for _, before in ipairs({ 0, 1, 3 }) do
      -- wrap: the error crosses the C boundary of the wrapper
      local f = coroutine.wrap(raiser(kind, before))
      for i = 1, before do assert(f(i) == i) end
      local ok, err = pcall(f)
      if mismatch(kind, ok, err) ~= 0 then bump("wrap " .. kind .. " " .. before) end
      -- the coroutine is dead now: a second call must fail, never re-run
      local ok2, err2 = pcall(f)
      if ok2 or type(err2) ~= "string" then bump("wrap dead " .. kind) end
    end
    -- create/resume returns the same object in the second result
    local co = coroutine.create(raiser(kind, 1))
    assert(coroutine.resume(co, "first"))
    local ok, err = coroutine.resume(co)
    if mismatch(kind, ok, err) ~= 0 then bump("resume " .. kind) end
  end
  -- move the collection to a different point of the round each time
  local mode = round % 3
  if mode == 0 then collectgarbage("collect")
  elseif mode == 1 then collectgarbage("step")
  else collectgarbage("step", 1) end
end

-- a wrap inside a wrap propagates the inner object unchanged
for _ = 1, 30 do
  local inner = coroutine.wrap(function () error(sentinel, 0) end)
  local outer = coroutine.wrap(function () inner() end)
  local ok, err = pcall(outer)
  if ok or not rawequal(err, sentinel) then bump("nested " .. type(err)) end
end

-- the error object is raised even when the call discards its results
-- (statement position, and not the last statement: a final call is a tail
-- call, whose result window is not empty - QA-003)
for _ = 1, 30 do
  local f = coroutine.wrap(function () error(sentinel, 0) end)
  local ok, err = pcall(function () f(); local _ = 1 end)
  if ok or not rawequal(err, sentinel) then bump("discarded " .. type(err)) end
end

-- a dead coroutine with a pending <close>: close reports the close error
for _ = 1, 30 do
  local co = coroutine.create(function ()
    local x <close> = setmetatable({}, { __close = function () error("close", 0) end })
    error("body", 0)
  end)
  coroutine.resume(co)
  local ok, err = coroutine.close(co)
  if ok or err ~= "close" then bump("close") end
end

local keys = {}
for k in pairs(lost) do keys[#keys + 1] = k end
table.sort(keys)
for _, k in ipairs(keys) do print("lost", k, lost[k]) end
print("coroutine error stress done", #keys)
