-- Shared process/file helpers for the executable test runners.
--
-- The runners must distinguish a real program mismatch from a broken
-- harness: a reference interpreter that never ran, a program killed by a
-- signal, a timeout, a missing output file or a sanitizer report are all
-- reported as such instead of silently comparing empty strings.
local M = {}

function M.shquote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- os.execute result normalization: returns ok, code (exit code, or
-- 128+signal as reported by the shell).
function M.run(cmd)
  local ok, why, code = os.execute(cmd)
  if ok == true then return true, 0 end
  if type(ok) == "number" then return ok == 0, ok end
  return false, code or why
end

function M.readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local d = f:read("*a")
  f:close()
  return d
end

function M.writefile(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

-- `timeout` exists on GNU coreutils; without it programs run unbounded.
function M.timeout_prefix(seconds)
  if M._has_timeout == nil then
    M._has_timeout = M.run("command -v timeout >/dev/null 2>&1")
  end
  if M._has_timeout and seconds and seconds > 0 then
    return string.format("timeout -k 1 %d ", seconds)
  end
  return ""
end

function M.timeout_seconds()
  return tonumber(os.getenv("LUANC_TIMEOUT") or "") or 20
end

-- Human-readable classification of an exit code captured by the shell.
function M.exit_label(code)
  code = tonumber(code)
  if code == nil then return "unknown" end
  if code == 124 then return "124 (timeout)" end
  if code == 137 then return "137 (killed after timeout)" end
  if code > 128 then return string.format("%d (signal %d)", code, code - 128) end
  return tostring(code)
end

function M.killed(code)
  code = tonumber(code)
  return code ~= nil and code > 128
end

-- Runs a command redirecting stdout/stderr to files and captures the exit
-- code. Returns code (string, trimmed) plus the two outputs.
function M.capture(cmd, outpath, errpath, codepath)
  M.run(string.format("%s > %s 2> %s; echo $? > %s",
    cmd, M.shquote(outpath), M.shquote(errpath), M.shquote(codepath)))
  local code = (M.readfile(codepath) or ""):gsub("%s+$", "")
  return code, M.readfile(outpath), M.readfile(errpath)
end

-- A sanitizer abort can still exit with a code that matches the reference
-- (both programs may end with status 1); the report itself is decisive.
function M.sanitizer_report(stderr)
  if not stderr then return nil end
  for _, marker in ipairs({ "AddressSanitizer", "UndefinedBehaviorSanitizer",
                            "LeakSanitizer", "runtime error:" }) do
    if stderr:find(marker, 1, true) then return marker end
  end
  return nil
end

return M
