-- Tiny test harness (no dependencies, Lua 5.1-5.5 compatible).

local M = { passed = 0, failed = 0, skipped = 0, failures = {}, skips = {}, current = nil, root = "." }

function M.describe(name, fn)
  local prev = M.current
  M.current = name
  fn()
  M.current = prev
end

--- Mark the running test as skipped. Only a missing precondition may skip a
-- test; a defect must stay a failure.
function M.skip(reason)
  error({ skip = reason or "precondition not available" }, 2)
end

function M.it(name, fn)
  local ok, err = pcall(fn)
  local full = (M.current and (M.current .. " / ") or "") .. name
  if ok then
    M.passed = M.passed + 1
  elseif type(err) == "table" and err.skip then
    M.skipped = M.skipped + 1
    M.skips[#M.skips + 1] = { name = full, reason = err.skip }
  else
    M.failed = M.failed + 1
    M.failures[#M.failures + 1] = {
      name = full,
      err = tostring(err),
    }
  end
end

function M.eq(actual, expected, msg)
  if actual ~= expected then
    error((msg and (msg .. ": ") or "") .. "expected " .. tostring(expected)
      .. ", got " .. tostring(actual), 2)
  end
end

function M.ok(value, msg)
  if not value then error(msg or "expected a truthy value", 2) end
end

function M.not_ok(value, msg)
  if value then error(msg or "expected a falsy value", 2) end
end

function M.contains(haystack, needle, msg)
  if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
    error((msg and (msg .. ": ") or "") .. "expected to find " .. tostring(needle)
      .. " in " .. tostring(haystack), 2)
  end
end

function M.not_contains(haystack, needle, msg)
  if type(haystack) == "string" and haystack:find(needle, 1, true) then
    error((msg and (msg .. ": ") or "") .. "did not expect " .. tostring(needle)
      .. " in " .. tostring(haystack), 2)
  end
end

function M.error_matches(fn, pattern, msg)
  local ok, err = pcall(fn)
  if ok then
    error((msg and (msg .. ": ") or "") .. "expected an error", 2)
  end
  if pattern and not tostring(err):find(pattern) then
    error((msg and (msg .. ": ") or "") .. "error '" .. tostring(err)
      .. "' does not match '" .. pattern .. "'", 2)
  end
end

--- Shebang line for generated shell wrappers. Android/Termux has no
-- /bin/sh: the system shell is /system/bin/sh.
function M.shell_shebang()
  for _, candidate in ipairs({ "/bin/sh", "/system/bin/sh" }) do
    local handle = io.open(candidate, "r")
    if handle then
      handle:close()
      return "#!" .. candidate
    end
  end
  return "#!/bin/sh"
end

--- Run a TermLib app on a headless terminal with scripted keys.
function M.run_app(opts)
  local tui = require("termlib")
  local terminal = tui.terminal.new({
    backend = "headless",
    script = opts.keys or {},
    width = opts.width or 40,
    height = opts.height or 10,
    size = opts.size,
  })
  local app = tui.app({
    terminal = terminal,
    quit_on_ctrl_c = opts.quit_on_ctrl_c,
  })
  app:set_root(opts.root)
  app:run()
  return app, terminal
end

function M.report()
  print(string.format("%d passed, %d failed, %d skipped", M.passed, M.failed, M.skipped))
  for _, failure in ipairs(M.failures) do
    print("FAIL: " .. failure.name)
    print("      " .. failure.err)
  end
  for _, skip in ipairs(M.skips) do
    print("SKIP: " .. skip.name)
    print("      " .. skip.reason)
  end
  if M.failed > 0 then
    os.exit(1)
  end
end

return M
