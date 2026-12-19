-- External project differential runner (generation 5).
--
-- Builds a pristine copy of every pinned project in corpus/external_g5.lua
-- twice -- once with real Xmake 3.1.3, once with luamake -- and records both
-- outcomes without dropping anything from the denominator.
--
--   lua corpus/external_runner.lua [--only name] [--keep]
--
-- The repositories are cloned by hand into build/corpus/external-g5/<name>;
-- the runner never modifies them (it copies `git archive HEAD`).

local script = arg and arg[0] or ""
local root = script:match("^(.*)[/\\]corpus[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/?.lua;" .. root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local util = require("luamake.util")

local ROOT = util.absolute(root)
-- Every path below is a host detail, overridable so the same runner works in
-- CI (where Xmake is downloaded and no local ncurses debs exist).
local XMAKE = os.getenv("XMAKE_BIN")
  or (ROOT .. "/build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64")
local XMAKE_HOME = os.getenv("XMAKE_HOME") or (ROOT .. "/build/xmake-home")
local XMAKE_LIBS = os.getenv("XMAKE_LIBS")
if not XMAKE_LIBS then
  XMAKE_LIBS = ROOT .. "/build/deb-ncurses/data/usr/lib/x86_64-linux-gnu:"
    .. ROOT .. "/build/deb-tinfo/data/usr/lib/x86_64-linux-gnu"
end
local XMAKE_CONFIGURE_TIMEOUT = os.getenv("XMAKE_CONFIGURE_TIMEOUT") or "180"
local XMAKE_BUILD_TIMEOUT = os.getenv("XMAKE_BUILD_TIMEOUT") or "300"
local LUAMAKE_TIMEOUT = os.getenv("LUAMAKE_TIMEOUT") or "900"
local LOG_DIR = os.getenv("CORPUS_LOG_DIR")
local LUA = util.interpreter()

local only, keep, entries_module = nil, false, "corpus.external_g5"
local argi = 1
while argi <= #arg do
  if arg[argi] == "--only" then
    argi = argi + 1
    only = arg[argi]
  elseif arg[argi] == "--keep" then
    keep = true
  elseif arg[argi] == "--entries" then
    argi = argi + 1
    entries_module = arg[argi]
  end
  argi = argi + 1
end

local entries = require(entries_module)
local workdir = ROOT .. "/build/corpus/g5"

local function run(cmd)
  local out = util.exec_capture(cmd .. " 2>&1; echo __EXIT__:$?") or ""
  local code = tonumber(out:match("__EXIT__:(%d+)%s*$") or "-1")
  out = out:gsub("__EXIT__:%d+%s*$", "")
  return code, out
end

local function quote(s) return util.shell_quote(s) end

local function xmake_env()
  local env = "HOME=" .. quote(XMAKE_HOME)
  if XMAKE_LIBS ~= "" then
    env = env .. " LD_LIBRARY_PATH=" .. quote(XMAKE_LIBS)
  end
  return env .. " TERM=dumb NO_COLOR=1"
end

local function build_xmake(dir)
  local cmd = "cd " .. quote(dir) .. " && " .. xmake_env()
    .. " timeout " .. XMAKE_CONFIGURE_TIMEOUT .. " " .. quote(XMAKE)
    .. " f -P . -m release >/dev/null 2>&1; "
    .. "cd " .. quote(dir) .. " && " .. xmake_env()
    .. " timeout " .. XMAKE_BUILD_TIMEOUT .. " " .. quote(XMAKE) .. " -P . -y"
  return run(cmd)
end

local function build_luamake(dir)
  -- Optional environment hooks for this corpus host: an Xmake-style package
  -- repository and a shared package cache (the runner itself never modifies
  -- the projects).
  local extra = ""
  local repo = os.getenv("LUAMAKE_XMAKE_REPO")
  if repo and repo ~= "" then extra = extra .. " --repo " .. quote(repo) end
  if os.getenv("LUAMAKE_PREFER_SYSTEM") == "1" then extra = extra .. " --prefer-system" end
  local cmd = "cd " .. quote(dir) .. " && timeout " .. LUAMAKE_TIMEOUT
    .. " " .. quote(LUA) .. " " .. quote(ROOT .. "/bin/luamake") .. " -P . build" .. extra
  return run(cmd)
end

-- Full per-project logs are useful for triage; in CI they are the only
-- evidence that survives the ephemeral runner.
local function write_log(name, side, code, output)
  if not LOG_DIR then return end
  util.mkdir_p(LOG_DIR)
  local header = string.format("# %s %s: exit %s\n", name, side, tostring(code))
  util.write_file(LOG_DIR .. "/" .. name .. "-" .. side .. ".log", header .. (output or ""))
end

local function copy_project(src, dest)
  util.mkdir_p(dest)
  local cmd = "git -C " .. quote(src) .. " archive HEAD | tar -x -C " .. quote(dest)
  return util.exec(cmd)
end

local results = {}
for _, entry in ipairs(entries) do
  if not only or entry.name:find(only, 1, true) then
    local src = ROOT .. "/" .. (entry.dir or ("build/corpus/external-g5/" .. entry.name))
    local result = { name = entry.name, commit = entry.commit }
    if not util.is_dir(src) then
      result.class = "missing"
      result.note = "clone missing: git clone " .. entry.repo .. " " .. src
        .. " && git -C " .. src .. " checkout " .. entry.commit
    else
      local head = util.trim(util.exec_capture(
        "git -C " .. quote(src) .. " rev-parse HEAD") or "")
      result.head = head
      if not entry.commit then result.commit = head end
      if head ~= entry.commit then
        result.note = "checkout HEAD differs from the pinned commit"
      end
      local base = workdir .. "/" .. entry.name
      util.remove_all(base, ROOT)
      local xdir, ldir = base .. "/xmake", base .. "/luamake"
      local copied = copy_project(src, xdir) and copy_project(src, ldir)
      if not copied then
        result.class = "copy-error"
      else
        local xcode, xout = build_xmake(xdir)
        local lcode, lout = build_luamake(ldir)
        result.xmake = xcode
        result.luamake = lcode
        write_log(entry.name, "xmake", xcode, xout)
        write_log(entry.name, "luamake", lcode, lout)
        if xcode == 0 and lcode == 0 then
          result.class = "equivalent-build"
        elseif xcode == 124 then
          -- Xmake itself did not finish: buildability is unknown, not proven.
          result.class = "xmake-timeout"
        elseif xcode == 0 then
          result.class = "incompatible"
        elseif lcode == 0 then
          result.class = "divergent"
        else
          result.class = "both-fail"
        end
        local first_error = lout:match("error:[^\n]*") or lout:match("([^\n]+)$")
        result.luamake_note = first_error
        if not keep then
          -- keep only logs, not whole build trees
          util.exec("rm -rf " .. quote(xdir .. "/build") .. " " .. quote(ldir .. "/build"))
        end
      end
    end
    results[#results + 1] = result
    print(string.format("%-24s xmake=%-4s luamake=%-4s %s",
      result.name, tostring(result.xmake or "-"), tostring(result.luamake or "-"),
      result.class))
    if result.luamake_note and result.class ~= "equivalent-build" then
      print("  " .. result.luamake_note)
    end
  end
end

local counts = {}
for _, result in ipairs(results) do
  counts[result.class] = (counts[result.class] or 0) + 1
end
print()
print(string.format(
  "external total=%d xmake-buildable=%d luamake-built=%d equivalent-build=%d incompatible=%d both-fail=%d divergent=%d xmake-timeout=%d missing=%d",
  #results,
  (counts["equivalent-build"] or 0) + (counts.incompatible or 0) + (counts.divergent or 0),
  (counts["equivalent-build"] or 0) + (counts.divergent or 0),
  counts["equivalent-build"] or 0, counts.incompatible or 0,
  counts["both-fail"] or 0, counts.divergent or 0,
  counts["xmake-timeout"] or 0, counts.missing or 0))

local out = { "return {" }
for _, result in ipairs(results) do
  out[#out + 1] = string.format(
    "  { name = %q, commit = %q, head = %q, xmake = %s, luamake = %s, class = %q, note = %q },",
    result.name, result.commit, result.head or "",
    tostring(result.xmake), tostring(result.luamake), result.class, result.note or result.luamake_note or "")
end
out[#out + 1] = "}"
util.write_file(workdir .. "/results.lua", table.concat(out, "\n") .. "\n")
print("results written to build/corpus/g5/results.lua")
