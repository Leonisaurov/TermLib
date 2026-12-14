-- Termux / Android compatibility diagnostic.
--
-- Run it inside Termux (or any POSIX shell) before building:
--
--   lua tools/termux-check.lua
--
-- It only inspects the environment and runs read-only probes; it never
-- installs anything. On a non-Termux host it reports that plainly instead of
-- pretending the platform was validated.

local root = (arg and arg[0] or ""):match("^(.*)[/\\]tools[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/?.lua;" .. root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local ok_count, fail_count, note_count = 0, 0, 0

local function report(status, name, detail)
  if status == "ok" then ok_count = ok_count + 1
  elseif status == "fail" then fail_count = fail_count + 1
  else note_count = note_count + 1 end
  print(string.format("%-4s %-34s %s", status:upper(), name, detail or ""))
end

local function check(name, fn)
  local ok, result = pcall(fn)
  if not ok then return report("fail", name, tostring(result)) end
  if result == true then return report("ok", name) end
  if result == false or result == nil then return report("fail", name) end
  report("note", name, tostring(result))
end

local function env(name)
  local value = os.getenv(name)
  return value ~= nil and value ~= "" and value or nil
end

local function command(name)
  local p = io.popen("command -v " .. name .. " 2>/dev/null")
  local path = p and p:read("*l")
  if p then p:close() end
  return path
end

-- Termux installs "lua5.4" (or another versioned name) without a "lua" alias.
-- An explicit LUA wins; otherwise try the usual names, newest first.
local LUA_CANDIDATES = { "lua", "lua5.5", "lua5.4", "lua5.3", "lua5.2", "lua5.1", "luajit" }

local function lua_interpreter()
  local explicit = env("LUA")
  if explicit then return explicit end
  for _, name in ipairs(LUA_CANDIDATES) do
    if command(name) then return name end
  end
  return nil
end

local function interpreter_version(interp)
  local p = io.popen(interp .. " -v 2>&1")
  local out = p and p:read("*a")
  if p then p:close() end
  return (out or ""):gsub("%s+$", "")
end
local termux = env("PREFIX") and env("PREFIX"):match("com%.termux") ~= nil
local android = termux or env("ANDROID_DATA") ~= nil or env("ANDROID_ROOT") ~= nil
print("Termux detected: " .. tostring(termux) .. (termux and "" or " (diagnostic still useful on any POSIX host)"))
print("Android environment: " .. tostring(android))
print()

check("PREFIX", function() return env("PREFIX") or "not set (not Termux)" end)
check("HOME", function() return env("HOME") or error("HOME is not set") end)
check("TMPDIR", function() return env("TMPDIR") or "not set (defaults to /tmp)" end)
check("LUA_PATH", function() return env("LUA_PATH") or "not set (the launcher sets it)" end)
check("TERM", function() return env("TERM") or "not set (plain-text backend will be used)" end)
check("TERMUX_VERSION", function() return env("TERMUX_VERSION") or "not set (not Termux)" end)
check("ANDROID_DATA", function() return env("ANDROID_DATA") or "not set (not Android)" end)
check("uname", function()
  local p = io.popen("uname -a 2>/dev/null")
  local out = p and p:read("*l")
  if p then p:close() end
  return out or "unavailable"
end)
check("interpreter", function()
  local interp = lua_interpreter()
  if not interp then
    return "no Lua interpreter found (" .. table.concat(LUA_CANDIDATES, ", ") .. ")"
  end
  local version = interpreter_version(interp)
  return interp .. ": " .. (version ~= "" and version or "no version output")
end)

for _, tool in ipairs({
  "sh", "find", "sed", "grep", "sort", "head", "tail", "mktemp", "kill",
  "sleep", "timeout", "tar", "gzip", "git", "curl", "gcc", "clang", "stty",
}) do
  check("command: " .. tool, function()
    local path = command(tool)
    return path and ("yes (" .. path .. ")") or "MISSING"
  end)
end

check("/proc/self/stat", function()
  local f = io.open("/proc/self/stat", "rb")
  if not f then return "not readable (process identity checks degrade)" end
  f:close()
  return true
end)

check("writable TMPDIR", function()
  local dir = env("TMPDIR") or "/tmp"
  local path = dir .. "/termlib-termux-check-" .. tostring(os.time())
  local f = assert(io.open(path, "wb"))
  f:write("ok")
  f:close()
  os.remove(path)
  return true
end)

check("io.popen", function()
  local p = io.popen("echo probe")
  local out = p and p:read("*l")
  if p then p:close() end
  return out == "probe" or error("io.popen is not usable")
end)

check("TermLib loads", function()
  local tui = require("termlib")
  return type(tui.app) == "function" or error("termlib.app is missing")
end)

check("TermLib headless render", function()
  local tui = require("termlib")
  -- The real headless flow (tests/test_app.lua): a headless terminal drives
  -- App:run(), and the final frame is App.last_plain.
  local terminal = tui.terminal.new{
    backend = "headless", script = {}, width = 60, height = 10,
  }
  local app = tui.app{ terminal = terminal }
  local box = tui.box{ border = "rounded" }
  box:add(tui.label("termux check"))
  app:set_root(box)
  app:run()
  local frame = app.last_plain
  if not frame or not frame:find("termux check", 1, true) then
    error("headless frame does not contain the label")
  end
  return true
end)

check("luamake runs", function()
  local lua = lua_interpreter()
  if not lua then error("no Lua interpreter found") end
  local launcher = root .. "/bin/luamake"
  local p = io.popen(lua .. " " .. launcher .. " --version 2>&1")
  local out = p and p:read("*a")
  if p then p:close() end
  if out and out:find("%d+%.%d+%.%d+") then return out:gsub("%s+$", "") end
  error("luamake --version failed: " .. tostring(out))
end)

print()
print(string.format("summary: %d ok, %d failures, %d notes", ok_count, fail_count, note_count))
if not termux then
  print("This host is not Termux: the result validates the environment probes only.")
end
os.exit(fail_count == 0 and 0 or 1)
