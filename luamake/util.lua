-- luamake: filesystem / path / process helpers (pure Lua + shell utilities).

local M = {}

--- Quote a string for the POSIX shell.
function M.shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

--- Run a shell command. Returns success, exit code.
function M.exec(cmd)
  local a, _, c = os.execute(cmd)
  if type(a) == "number" then return a == 0, a end
  return a == true and (c == nil or c == 0), c
end

--- Run a shell command and capture stdout.
function M.exec_capture(cmd)
  local p = io.popen(cmd)
  if not p then return nil end
  local out = p:read("*a")
  p:close()
  return out
end

function M.read_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

function M.write_file(path, data)
  M.mkdir_p(M.dirname(path))
  local f, err = io.open(path, "wb")
  if not f then error("cannot write " .. path .. ": " .. tostring(err), 0) end
  f:write(data)
  f:close()
end

--- Write a file atomically (temp file + rename) so interrupted builds never
-- leave half-written metadata behind.
function M.write_file_atomic(path, data)
  M.mkdir_p(M.dirname(path))
  local tmp = path .. ".tmp." .. tostring(os.time()) .. "." .. tostring(math.random(100000, 999999))
  local f, err = io.open(tmp, "wb")
  if not f then error("cannot write " .. tmp .. ": " .. tostring(err), 0) end
  f:write(data)
  f:close()
  local ok, rename_err = os.rename(tmp, path)
  if not ok then
    os.remove(tmp)
    error("cannot rename " .. tmp .. " to " .. path .. ": " .. tostring(rename_err), 0)
  end
end

function M.copy_file(src, dst)
  local data = M.read_file(src)
  if not data then error("cannot read " .. src, 0) end
  M.write_file(dst, data)
end

function M.chmod_x(path)
  M.exec("chmod +x " .. M.shell_quote(path))
end

local IS_WINDOWS = package.config:sub(1, 1) == "\\"

--- Normalize a relative or absolute path (handles . and ..).
function M.normalize(path)
  path = tostring(path)
  if IS_WINDOWS then path = path:gsub("\\", "/") end
  local absolute = path:sub(1, 1) == "/"
  local parts = {}
  for part in path:gmatch("[^/]+") do
    if part == ".." then
      if #parts > 0 and parts[#parts] ~= ".." then
        table.remove(parts)
      elseif not absolute then
        parts[#parts + 1] = ".."
      end
    elseif part ~= "." then
      parts[#parts + 1] = part
    end
  end
  local out = table.concat(parts, "/")
  if absolute then return "/" .. out end
  if out == "" then return "." end
  return out
end

function M.join(...)
  local parts = {}
  for _, p in ipairs({ ... }) do
    if p and p ~= "" then parts[#parts + 1] = tostring(p) end
  end
  if #parts == 0 then return "." end
  return M.normalize(table.concat(parts, "/"))
end

function M.is_absolute(path)
  return tostring(path):sub(1, 1) == "/"
end

--- Turn a path into an absolute one (POSIX, resolved against the cwd).
-- The cwd is cached: luamake never changes its own working directory.
local cwd_cache
function M.absolute(path)
  path = M.normalize(path)
  if M.is_absolute(path) then return path end
  if not cwd_cache then
    cwd_cache = M.trim(M.exec_capture("pwd") or ".")
    if cwd_cache == "" then cwd_cache = "." end
  end
  return M.normalize(cwd_cache .. "/" .. path)
end

function M.dirname(path)
  path = M.normalize(path)
  local dir = path:match("^(.*)/[^/]+$")
  if not dir then return "." end
  if dir == "" then return "/" end
  return dir
end

function M.basename(path)
  path = M.normalize(path)
  return path:match("([^/]+)$") or path
end

function M.extension(path)
  return tostring(path):match("%.([^./]+)$")
end

--- Relative path from directory `from` to path `to` (both normalized).
function M.relative(from, to)
  from = M.normalize(from)
  to = M.normalize(to)
  local from_parts, to_parts = {}, {}
  if from ~= "." then
    for p in from:gmatch("[^/]+") do from_parts[#from_parts + 1] = p end
  end
  if to ~= "." then
    for p in to:gmatch("[^/]+") do to_parts[#to_parts + 1] = p end
  end
  local i = 1
  while i <= #from_parts and i <= #to_parts and from_parts[i] == to_parts[i] do
    i = i + 1
  end
  local out = {}
  for _ = i, #from_parts do out[#out + 1] = ".." end
  for j = i, #to_parts do out[#out + 1] = to_parts[j] end
  if #out == 0 then return "." end
  return table.concat(out, "/")
end

--- True when path is a directory.
-- On POSIX, fopen() succeeds on a directory, so "path/." discriminates a
-- directory from a file without spawning a shell (a hot path in builds).
-- An existing but unreadable directory cannot be opened, so only then is a
-- real stat paid for: `os.rename(path, path)` tells existence without
-- touching the directory contents.
function M.is_dir(path)
  if tostring(path) == "" then return false end
  path = M.normalize(path)
  if IS_WINDOWS then
    local out = M.exec_capture("test -d " .. M.shell_quote(path) .. " && echo yes")
    return out ~= nil and out:find("yes", 1, true) ~= nil
  end
  local f = io.open(path .. "/.", "r")
  if f then f:close(); return true end
  if os.rename(path, path) then
    local out = M.exec_capture("test -d " .. M.shell_quote(path) .. " && echo yes")
    return out ~= nil and out:find("yes", 1, true) ~= nil
  end
  return false
end

function M.exists(path)
  local f = io.open(path, "rb")
  if f then f:close(); return true end
  return M.is_dir(path)
end

--- True for a regular file (or a symlink to one), false for a directory.
function M.is_file(path)
  if tostring(path) == "" then return false end
  path = M.normalize(path)
  local out = M.exec_capture("test -f " .. M.shell_quote(path) .. " && echo yes")
  return out ~= nil and out:find("yes", 1, true) ~= nil
end

--- Create a directory tree. The existence check is a syscall, not a shell,
-- and mkdir only runs when the directory is really missing.
function M.mkdir_p(path)
  path = M.normalize(path)
  if path == "." or path == "" then return end
  if not M.is_dir(path) then
    M.exec("mkdir -p " .. M.shell_quote(path))
  end
end

--- Guarded recursive removal: refuses paths outside root.
function M.remove_all(path, root)
  path = M.normalize(path)
  root = M.normalize(root or ".")
  local rel = M.relative(root, path)
  if rel:sub(1, 2) == ".." or rel == ".." then
    error("refusing to remove " .. path .. " outside " .. root, 0)
  end
  if path == "." or path == "/" then
    error("refusing to remove " .. path, 0)
  end
  if M.exists(path) then
    M.exec("rm -rf " .. M.shell_quote(path))
  end
end

--- All files under root (recursive), sorted, as absolute-or-relative paths.
function M.list_files(root)
  local out = M.exec_capture("find " .. M.shell_quote(root) .. " -type f 2>/dev/null")
  local files = {}
  for line in (out or ""):gmatch("[^\n]+") do files[#files + 1] = line end
  table.sort(files)
  return files
end

--- The Lua interpreter running this script.
-- An explicit LUA environment variable wins: it lets a test harness point
-- child processes at a wrapper (e.g. a cross interpreter under qemu) even
-- when argv[-1] is not directly executable by the host shell.
local interpreter_cache
local function interpreter_exists(path)
  if path:find("[/\\]") then return M.exists(path) end
  return M.trim(M.exec_capture("command -v " .. M.shell_quote(path) .. " 2>/dev/null") or "") ~= ""
end

function M.interpreter()
  if interpreter_cache then return interpreter_cache end
  local env = os.getenv("LUA")
  if env and env ~= "" then
    interpreter_cache = env
    return env
  end
  -- LuaJIT with `-e` puts the chunk itself in arg[-1], so a value is only
  -- trusted when it resolves to a real executable.
  if arg and arg[-1] and arg[-1] ~= "" and arg[-1]:sub(1, 1) ~= "-"
    and interpreter_exists(arg[-1]) then
    local path = arg[-1]
    -- Commands that change directory (package builds, job cwd) need an
    -- absolute interpreter path; arg[-1] is often relative.
    if path:find("[/\\]") and not M.is_absolute(path) then
      path = M.absolute(path)
    end
    interpreter_cache = path
    return path
  end
  -- Embedded Lua or `lua -e`: argv has no interpreter. Termux installs
  -- "lua5.4" without a "lua" alias, so probe the usual names.
  for _, name in ipairs({ "lua", "lua5.5", "lua5.4", "lua5.3", "lua5.2", "lua5.1", "luajit" }) do
    if interpreter_exists(name) then
      interpreter_cache = name
      return name
    end
  end
  interpreter_cache = "lua"
  return "lua"
end

-- A natively compiled LuaMake has no interpreter behind it. It can still run
-- Lua scripts (the launcher, the package install driver) by re-executing
-- itself with --run-script, which cli.lua implements. init.lua registers the
-- executable path when there is no interpreter.
local native_self

function M.set_native_self(path)
  native_self = path
end

function M.native_self()
  return native_self
end

--- Command prefix (already shell-quoted) that runs a Lua file with arguments.
-- Conventional hosts use the interpreter; a native LuaMake uses itself.
function M.lua_runner()
  if native_self then
    return M.shell_quote(native_self) .. " --run-script"
  end
  return M.shell_quote(M.interpreter())
end

function M.split_lines(s)
  local lines = {}
  for line in (s .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  return lines
end

function M.trim(s)
  return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

return M
