-- Focused coroutine + JNI-backed LÖVE API fixture.
--
-- Runs the same source under conventional LÖVE 11.5 (LuaJIT) and LuaNC
-- AOT Native LÖVE.  Every coroutine phase calls LÖVE APIs that cross JNI
-- on Android (window title, safe area, system background-music query,
-- vibrate, clipboard set/get), including after yields, in nested
-- coroutines, after an error, through coroutine.wrap, around close, and
-- across successive engine frames.
local M = {}

local function log(text)
  print("TERMLIB_ANDROID COROUTINE " .. text)
end

local function jni(tag)
  local ok, err = pcall(function()
    love.window.setTitle("TermLib LOVE Coroutine " .. tag)
    local x, y, w, h = love.window.getSafeArea()
    assert(type(x) == "number" and type(y) == "number" and
           type(w) == "number" and type(h) == "number", "bad safe-area result")
    local bg = love.system.hasBackgroundMusic()
    assert(type(bg) == "boolean", "bad background-music result")
    love.system.vibrate(0.005)
    local text = "termlib-co-" .. tag
    love.system.setClipboardText(text)
    local got = love.system.getClipboardText()
    assert(got == text, "clipboard mismatch: got " .. tostring(got))
  end)
  if not ok then
    return false, tostring(err)
  end
  return true, ""
end

local function subtest(name, fn)
  local ok, err = pcall(fn)
  if ok then
    log(name .. "=ok")
    return true
  end
  log(name .. "=fail err=" .. tostring(err))
  return false
end

local function test_basic()
  local co = coroutine.create(function(seed)
    assert(seed == 10, "bad resume argument")
    local ok, err = jni("basic-a")
    assert(ok, err)
    -- A LÖVE wrapper that calls back into Lua (luax_convobj), a filesystem
    -- read and the Android print replacement all run inside the coroutine.
    local font = love.graphics.newFont(13)
    assert(font ~= nil, "newFont in coroutine failed")
    local blip = love.filesystem.read("assets/blip.wav")
    assert(blip and #blip > 0, "filesystem read in coroutine failed")
    print("TERMLIB_ANDROID COROUTINE print=ok")
    local passed = coroutine.yield("first-yield")
    assert(passed == "second-resume", "bad resumed argument")
    ok, err = jni("basic-b")
    assert(ok, err)
    return "basic-done", 2
  end)
  local ok, v = coroutine.resume(co, 10)
  assert(ok and v == "first-yield", "first resume failed")
  assert(coroutine.status(co) == "suspended", "expected suspended")
  local ok2, a, b = coroutine.resume(co, "second-resume")
  assert(ok2 and a == "basic-done" and b == 2, "second resume failed")
  assert(coroutine.status(co) == "dead", "expected dead")
  local ok3, err3 = coroutine.resume(co)
  assert(not ok3 and tostring(err3):find("cannot resume dead", 1, true),
         "dead resume did not error")
end

local function test_nested()
  local inner = coroutine.create(function(v)
    local ok, err = jni("inner-a")
    assert(ok, err)
    local x = coroutine.yield(v * 2)
    assert(x == "inner-r2", "bad inner resume")
    ok, err = jni("inner-b")
    assert(ok, err)
    return "inner-done"
  end)
  local outer = coroutine.create(function()
    local ok, err = jni("outer-a")
    assert(ok, err)
    local iok, iv = coroutine.resume(inner, 21)
    assert(iok and iv == 42, "inner first resume failed")
    ok, err = jni("outer-b")
    assert(ok, err)
    local r = coroutine.yield("outer-yield")
    assert(r == "outer-r2", "bad outer resume")
    local iok2, iv2 = coroutine.resume(inner, "inner-r2")
    assert(iok2 and iv2 == "inner-done", "inner second resume failed")
    ok, err = jni("outer-c")
    assert(ok, err)
    return "outer-done"
  end)
  local ok, v = coroutine.resume(outer)
  assert(ok and v == "outer-yield", "outer first resume failed")
  local ok2, v2 = coroutine.resume(outer, "outer-r2")
  assert(ok2 and v2 == "outer-done", "outer second resume failed")
end

local function test_error()
  local co = coroutine.create(function()
    local ok, err = jni("error-a")
    assert(ok, err)
    error("coroutine_probe_boom")
  end)
  local ok, err = coroutine.resume(co)
  assert(not ok and tostring(err):find("coroutine_probe_boom", 1, true),
         "coroutine error not propagated")
  assert(coroutine.status(co) == "dead", "errored coroutine not dead")
  local ok2, err2 = coroutine.resume(co)
  assert(not ok2 and tostring(err2):find("cannot resume dead", 1, true),
         "errored coroutine resumed after death")
end

local function test_close()
  if type(coroutine.close) ~= "function" then
    log("close=skipped")
    return true, false
  end
  local co = coroutine.create(function()
    local ok, err = jni("close-a")
    assert(ok, err)
    coroutine.yield("close-yield")
    return "should-not-resume"
  end)
  local ok, v = coroutine.resume(co)
  assert(ok and v == "close-yield", "close coroutine did not yield")
  local cok, cerr = coroutine.close(co)
  assert(cok, "coroutine.close failed: " .. tostring(cerr))
  assert(coroutine.status(co) == "dead", "closed coroutine not dead")
  local rok, rerr = coroutine.resume(co)
  assert(not rok and tostring(rerr):find("cannot resume dead", 1, true),
         "closed coroutine resumed")
  return true, true
end

local function test_wrap()
  local wrapped = coroutine.wrap(function(arg)
    assert(arg == "wrap-arg", "bad wrapped argument")
    local ok, err = jni("wrap-a")
    assert(ok, err)
    local r = coroutine.yield("wrap-yield")
    assert(r == "wrap-r2", "bad wrapped resume")
    ok, err = jni("wrap-b")
    assert(ok, err)
    return "wrap-done"
  end)
  local first = wrapped("wrap-arg")
  assert(first == "wrap-yield", "wrap first yield failed")
  local second = wrapped("wrap-r2")
  assert(second == "wrap-done", "wrap completion failed")
  local failing = coroutine.wrap(function()
    local ok, err = jni("wrap-error")
    assert(ok, err)
    error("wrap_probe_boom")
  end)
  local ok, err = pcall(failing)
  assert(not ok and tostring(err):find("wrap_probe_boom", 1, true),
         "wrapped coroutine error not propagated")
end

local lifecycle = nil
local lifecycle_index = 0
local lifecycle_done = false

function M.start_lifecycle()
  lifecycle_done = false
  lifecycle_index = 1
  lifecycle = coroutine.create(function()
    for i = 1, 3 do
      local ok, err = jni("lifecycle-" .. i)
      assert(ok, err)
      local got = coroutine.yield(i)
      assert(got == "life-resume-" .. i, "bad lifecycle resume")
    end
    return "lifecycle-done"
  end)
  local ok, value = coroutine.resume(lifecycle)
  if not (ok and value == 1) then
    log("lifecycle=fail err=" .. tostring(value))
    lifecycle_done = true
    return
  end
  log("lifecycle=start")
end

function M.update_lifecycle()
  if lifecycle == nil or lifecycle_done then
    return
  end
  local current = lifecycle_index
  local ok, value = coroutine.resume(lifecycle, "life-resume-" .. current)
  if not ok then
    log("lifecycle=fail err=" .. tostring(value))
    lifecycle_done = true
    return
  end
  if coroutine.status(lifecycle) == "dead" then
    if value == "lifecycle-done" then
      log("lifecycle=ok steps=3")
    else
      log("lifecycle=fail err=unexpected finish " .. tostring(value))
    end
    lifecycle_done = true
  elseif value == current + 1 then
    lifecycle_index = current + 1
  else
    log("lifecycle=fail err=unexpected yield " .. tostring(value))
    lifecycle_done = true
  end
end

function M.run()
  local passed = 0
  local failed = 0
  local close_supported = false
  if subtest("basic", test_basic) then passed = passed + 1 else failed = failed + 1 end
  if subtest("nested", test_nested) then passed = passed + 1 else failed = failed + 1 end
  if subtest("error", test_error) then passed = passed + 1 else failed = failed + 1 end
  local close_ok, closed, supported = pcall(test_close)
  if close_ok and closed then
    if supported then log("close=ok") end
    passed = passed + 1
    close_supported = supported == true
  else
    log("close=fail err=" .. tostring(closed))
    failed = failed + 1
  end
  if subtest("wrap", test_wrap) then passed = passed + 1 else failed = failed + 1 end
  log(string.format("summary pass=%d fail=%d close_api=%s",
    passed, failed, tostring(close_supported)))
  return passed, failed, close_supported
end

return M
