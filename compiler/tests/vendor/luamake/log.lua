-- luamake: console logging.

local M = { verbose = false }

local color_cache
local function use_color()
  if color_cache ~= nil then return color_cache end
  if os.getenv("NO_COLOR") then
    color_cache = false
    return false
  end
  local ok = os.execute("test -t 1")
  color_cache = (ok == true or ok == 0)
  return color_cache
end

local function paint(code, s)
  if use_color() then return "\27[" .. code .. "m" .. s .. "\27[0m" end
  return s
end

function M.set_verbose(v)
  M.verbose = v and true or false
end

function M.step(msg) print(paint("36", "→") .. " " .. msg) end
function M.ok(msg) print(paint("32", "✓") .. " " .. msg) end
function M.warn(msg) print(paint("33", "warning:") .. " " .. msg) end
function M.error(msg) print(paint("31", "error:") .. " " .. msg) end
function M.info(msg) print(tostring(msg)) end

function M.debug(msg)
  if M.verbose then print(paint("90", "· " .. msg)) end
end

--- Print an error and terminate with status 1.
function M.fatal(msg)
  M.error(msg)
  os.exit(1)
end

return M
