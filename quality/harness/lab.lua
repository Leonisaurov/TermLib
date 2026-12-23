-- Independent quality-lab harness for the TermLib / LuaMake / LuaNC audit.
--
-- It intentionally does not reuse the product test harness: everything here
-- drives the public CLI (tools/luanc.lua) and the reference interpreter as
-- black boxes, so a bug in the product's own harness cannot hide a bug.
--
-- Host requirements: a Lua 5.4 interpreter (or LUA override) and a POSIX
-- shell with `timeout`, `mkdir`, `rm`.

local M = {}

local function script_dir()
  local src = debug.getinfo(1, "S").source
  if src:sub(1, 1) == "@" then src = src:sub(2) end
  return src:match("^(.*)[/\\][^/\\]*$") or "."
end

local function file_exists(path)
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

local function normalize(path)
  local absolute = path:sub(1, 1) == "/"
  local parts = {}
  for part in path:gmatch("[^/]+") do
    if part == ".." then
      if #parts > 0 and parts[#parts] ~= ".." then parts[#parts] = nil
      elseif not absolute then parts[#parts + 1] = ".." end
    elseif part ~= "." then
      parts[#parts + 1] = part
    end
  end
  return (absolute and "/" or "") .. table.concat(parts, "/")
end

local function cwd()
  local pwd = os.getenv("PWD")
  if pwd and pwd:sub(1, 1) == "/" then return pwd end
  local p = io.popen("pwd")
  local d = p:read("*l")
  p:close()
  return d or "/"
end

local function absolute(path)
  if path:sub(1, 1) == "/" then return normalize(path) end
  return normalize(cwd() .. "/" .. path)
end

-- Walk up from the harness directory until the lab root (quality/PINS).
local function find_root()
  local dir = script_dir()
  for _ = 1, 6 do
    if file_exists(dir .. "/PINS") then return absolute(dir) end
    dir = dir .. "/.."
  end
  error("quality lab root not found (PINS missing above " .. script_dir() .. ")")
end

M.quality = find_root()
M.repo = normalize(M.quality .. "/..")
-- Product tree under audit. Defaults to this worktree; PRODUCT_ROOT points it
-- at a materialized snapshot of another revision (quality/scripts/setup.sh).
M.product = absolute(os.getenv("PRODUCT_ROOT") or M.repo)
M.luanc = absolute(os.getenv("LUANC_ROOT") or (M.quality .. "/.work/luanc"))
M.reference = os.getenv("LUA") or "lua5.4"
M.host_lua = os.getenv("HOST_LUA") or "lua5.4"
M.timeout = tonumber(os.getenv("QUALITY_TIMEOUT") or "") or 20
M.tmp_base = os.getenv("QUALITY_TMP") or os.getenv("TMPDIR") or "/tmp/opencode"
M.counter = 0
M.scratch = nil

function M.shquote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- Exact commit of a tree: the pin written by setup.sh, else git HEAD.
-- Never guesses: returns "" when the tree carries no provenance.
function M.ref_of(root)
  root = root or M.product
  local pinned = M.readfile(root .. "/.quality-ref")
  if pinned then return (pinned:gsub("%s+$", "")) end
  local p = io.popen("git -C " .. M.shquote(root) .. " rev-parse HEAD 2>/dev/null")
  if not p then return "" end
  local head = p:read("*l") or ""
  p:close()
  return head
end

function M.pins()
  return { product = M.ref_of(M.product), luanc = M.ref_of(M.luanc) }
end

function M.readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

function M.writefile(path, data)
  local f = assert(io.open(path, "wb"), "cannot write " .. path)
  f:write(data)
  f:close()
end

function M.mkdirp(path)
  os.execute("mkdir -p " .. M.shquote(path))
end

function M.workdir(name)
  M.counter = M.counter + 1
  -- tostring({}) carries the process address: unique across parallel runs,
  -- unlike os.time() alone.
  local unique = tostring({}):match("0x(%x+)") or tostring(os.clock()):gsub("%D", "")
  local dir = string.format("%s/%s-%s-%d", M.tmp_base, name, unique, M.counter)
  M.mkdirp(dir)
  if not M.scratch then M.scratch = dir end
  return dir
end

-- Run `cmd` with stdout/stderr captured. Returns exit code (128+signal for a
-- signal), stdout, stderr. A timeout reports 124, like coreutils timeout.
function M.exec(cmd, opts)
  opts = opts or {}
  local dir = opts.dir or M.scratch or M.workdir("exec")
  M.counter = M.counter + 1
  local out = string.format("%s/cmd-%d.out", dir, M.counter)
  local err = string.format("%s/cmd-%d.err", dir, M.counter)
  local full = cmd
  local tmo = opts.timeout or M.timeout
  if tmo and tmo > 0 then full = "timeout " .. tmo .. " " .. full end
  if opts.cwd then full = "cd " .. M.shquote(opts.cwd) .. " && " .. full end
  -- The stdin/stdout redirections apply to the LAST command of a pipeline,
  -- which would clobber e.g. `echo hi | head -1`; a group keeps the pipe.
  full = "{ " .. full .. " ; } > " .. M.shquote(out) .. " 2> " .. M.shquote(err)
    .. " < " .. M.shquote(opts.stdin or "/dev/null")
  local ok, what, code = os.execute(full)
  local rc
  if ok == true then rc = 0
  elseif what == "exit" then rc = code
  else rc = 128 + (code or 0) end
  local o = M.readfile(out) or ""
  local e = M.readfile(err) or ""
  if not opts.keep_output then
    os.remove(out); os.remove(err)
  end
  return rc, o, e
end

function M.killed(rc)
  return rc == 124 or rc >= 128
end

function M.exit_label(rc)
  if rc == 124 then return "timeout" end
  if rc >= 128 then return "signal " .. (rc - 128) end
  return "exit " .. rc
end

-- Reference interpreter on a source file.
function M.reference_run(file, opts)
  opts = opts or {}
  local cmd = M.reference .. " " .. M.shquote(file)
  return M.exec(cmd, opts)
end

-- Compile a source file through the real LuaNC CLI.
-- opts: level (0..2, default 1), mode ("strict"|"dynamic"), outdir, extra.
function M.compile(file, opts)
  opts = opts or {}
  local level = opts.level or 1
  local mode = opts.mode or "strict"
  local outdir = opts.outdir or (M.scratch .. "/build")
  M.mkdirp(outdir)
  local name = file:match("([^/\\]+)%.lua$") or "prog"
  local exe = string.format("%s/%s.O%d.%s", outdir, name, level, mode)
  local cmd = table.concat({
    M.host_lua, M.shquote(M.luanc .. "/compiler/tools/luanc.lua"),
    "compile", M.shquote(file),
    "--aot=" .. mode, "-O" .. level,
    "-o", M.shquote(exe),
  }, " ")
  if opts.measure then
    -- GNU time writes to stderr: wall seconds and peak RSS (KB) of the whole
    -- compile, the CLI and the C compiler it spawns. An independent
    -- instrument: it needs no cooperation from the compiler.
    cmd = "/usr/bin/time -f '__LAB_MEASURE__ %e %M' " .. cmd
  end
  if opts.env then cmd = "env " .. opts.env .. " " .. cmd end
  if opts.extra then cmd = cmd .. " " .. opts.extra end
  local rc, out, err = M.exec(cmd, { timeout = opts.timeout or 120, dir = outdir })
  local measure
  if opts.measure then
    local secs, rss = err:match("__LAB_MEASURE__ ([%d%.]+) (%d+)")
    if secs then measure = { seconds = tonumber(secs), rss_kb = tonumber(rss) } end
  end
  if rc ~= 0 then
    return nil, string.format("compile exit %d\nstdout: %s\nstderr: %s",
      rc, out:gsub("%s+$", ""), err:gsub("%s+$", "")), measure
  end
  if not file_exists(exe) then return nil, "compiler exited 0 but produced no executable", measure end
  return exe, nil, measure
end

function M.run_exe(exe, opts)
  opts = opts or {}
  -- `env` keeps the assignment a real environment for the executable even
  -- when a timeout wrapper is prepended by exec(). The separator is
  -- mandatory: without it the assignment and the path become one word.
  local prefix = opts.env and ("env " .. opts.env:gsub("%s+$", "") .. " ") or ""
  return M.exec(prefix .. M.shquote(exe) .. (opts.args and (" " .. opts.args) or ""), opts)
end

-- First differing line of two strings.
function M.first_diff(ref, got)
  local rl, gl = {}, {}
  for line in (ref .. "\n"):gmatch("([^\n]*)\n") do rl[#rl + 1] = line end
  for line in (got .. "\n"):gmatch("([^\n]*)\n") do gl[#gl + 1] = line end
  for i = 1, math.max(#rl, #gl) do
    if rl[i] ~= gl[i] then
      return i, rl[i] or "<eof>", gl[i] or "<eof>"
    end
  end
  return nil
end

-- Classify a differential result. Returns status, detail.
-- stderr is never compared textually (diagnostic wording is not a contract),
-- but a sanitizer report or a signal always fails.
function M.classify(ref_code, ref_out, act_code, act_out, act_err)
  if act_err and (act_err:find("AddressSanitizer") or act_err:find("UndefinedBehaviorSanitizer")
      or act_err:find("runtime error:") or act_err:find("LeakSanitizer")) then
    return "SANITIZER", (act_err:gsub("%s+$", ""):sub(1, 400))
  end
  if act_code == 124 then return "TIMEOUT", "native executable timed out" end
  if act_code >= 128 then
    return "CRASH", M.exit_label(act_code) .. " (reference " .. M.exit_label(ref_code) .. ")"
  end
  if ref_out ~= act_out then
    local line, r, g = M.first_diff(ref_out, act_out)
    return "STDOUT_DIFF", string.format("line %d: ref=%q got=%q", line or 0, r or "", g or "")
  end
  if ref_code ~= act_code then
    return "EXIT_DIFF", string.format("reference %s, native %s",
      M.exit_label(ref_code), M.exit_label(act_code))
  end
  return "OK"
end

return M
