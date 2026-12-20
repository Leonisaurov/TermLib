-- External project differential runner (generation 9).
--
-- Builds a pristine copy of every pinned project in a manifest twice -- once
-- with real Xmake 3.1.3, once with luamake -- and records both outcomes
-- without dropping anything from the denominator.
--
--   lua corpus/external_runner.lua [--only name] [--keep] [--entries MODULE]
--                                  [--require-builds N]
--
-- The repositories are cloned by corpus/ci_run.sh into
-- build/corpus/external-g5/<name> (or any directory the entry pins); the
-- runner never modifies them (it copies `git archive HEAD`). A clone whose
-- HEAD is not exactly the pinned commit is classified and NOT built: a result
-- from another commit cannot be attributed to the pinned one.

local script = arg and arg[0] or ""
local root = script:match("^(.*)[/\\]corpus[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/?.lua;" .. root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local util = require("luamake.util")
local harness = require("corpus.harness")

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

local only, keep, entries_module, require_builds = nil, false, "corpus.external_g5", 0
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
  elseif arg[argi] == "--require-builds" then
    argi = argi + 1
    require_builds = tonumber(arg[argi]) or 0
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

-- Configuration and build are separate stages with separate exit codes and
-- separate logs: a configure failure is not a build failure.
local function build_xmake(dir)
  local env = xmake_env()
  local ccode, cout = run(env .. " timeout " .. XMAKE_CONFIGURE_TIMEOUT .. " "
    .. quote(XMAKE) .. " f -P " .. quote(dir) .. " -m release -y")
  local bcode, bout = run(env .. " timeout " .. XMAKE_BUILD_TIMEOUT .. " "
    .. quote(XMAKE) .. " -P " .. quote(dir) .. " -y")
  return ccode, cout, bcode, bout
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
local function write_log(name, stage, code, output)
  if not LOG_DIR then return end
  util.mkdir_p(LOG_DIR)
  local header = string.format("# %s %s: exit %s\n", name, stage, tostring(code))
  util.write_file(LOG_DIR .. "/" .. name .. "-" .. stage .. ".log", header .. (output or ""))
end

-- Copy the clone at its (verified) HEAD into a fresh directory. Both steps are
-- checked: a pipeline would only report tar's exit code.
local function copy_project(src, dest)
  util.mkdir_p(dest)
  local archive = dest .. ".tar"
  local ok, code = util.exec("git -C " .. quote(src) .. " archive -o " .. quote(archive) .. " HEAD")
  if not ok then
    return false, "git archive exited " .. tostring(code)
  end
  local ok2, code2 = util.exec("tar -xf " .. quote(archive) .. " -C " .. quote(dest))
  util.exec("rm -f " .. quote(archive))
  if not ok2 then
    return false, "tar exited " .. tostring(code2)
  end
  return true
end

local function is_git_checkout(dir)
  if not util.is_dir(dir) then return false end
  local ok = util.exec("git -C " .. quote(dir) .. " rev-parse --is-inside-work-tree >/dev/null 2>&1")
  return ok and true or false
end

local results = {}
for _, entry in ipairs(entries) do
  if not only or entry.name:find(only, 1, true) then
    local src = harness.source_dir(ROOT, entry, "build/corpus/external-g5/" .. entry.name)
    local result = { name = entry.name, commit = entry.commit }
    if not is_git_checkout(src) then
      result.class = harness.classify({ clone_error = entry.clone_error or "not a git checkout" })
      result.note = entry.clone_error
        or ("clone missing: git clone " .. entry.repo .. " " .. src
          .. " && git -C " .. src .. " checkout " .. tostring(entry.commit))
    else
      local head = util.trim(util.exec_capture(
        "git -C " .. quote(src) .. " rev-parse HEAD") or "")
      result.head = head
      if entry.commit and entry.commit ~= "" and head ~= entry.commit then
        -- Never attribute a build of HEAD to the pinned commit.
        result.class = "checkout-mismatch"
        result.note = "HEAD " .. head .. " differs from pinned " .. entry.commit
      else
        if not entry.commit or entry.commit == "" then result.commit = head end
        local base = workdir .. "/" .. entry.name
        util.remove_all(base, ROOT)
        local xdir, ldir = base .. "/xmake", base .. "/luamake"
        local copied, copy_note = copy_project(src, xdir)
        if copied then copied, copy_note = copy_project(src, ldir) end
        if not copied then
          result.class = "copy-error"
          result.note = copy_note
        else
          local xccode, xcout, xbcode, xbout = build_xmake(xdir)
          local lcode, lout = build_luamake(ldir)
          result.config, result.build, result.xmake, result.luamake = xccode, xbcode, xbcode, lcode
          write_log(entry.name, "xmake-config", xccode, xcout)
          write_log(entry.name, "xmake-build", xbcode, xbout)
          write_log(entry.name, "luamake", lcode, lout)
          result.class = harness.classify(result)
          local first_error = lout:match("error:[^\n]*") or lout:match("([^\n]+)$")
          result.luamake_note = first_error
          if not keep then
            -- keep only logs, not whole build trees
            util.exec("rm -rf " .. quote(xdir .. "/build") .. " " .. quote(ldir .. "/build"))
          end
        end
      end
    end
    results[#results + 1] = result
    print(string.format("%-32s xmake=%-4s luamake=%-4s %s",
      result.name, tostring(result.xmake or "-"), tostring(result.luamake or "-"),
      result.class))
    if result.note then
      print("  " .. result.note)
    elseif result.luamake_note and result.class ~= "equivalent-build" then
      print("  " .. result.luamake_note)
    end
  end
end

local summary = harness.summarize(results)
print()
print(string.format(
  "external total=%d xmake-buildable=%d luamake-built=%d equivalent-build=%d "
    .. "incompatible=%d both-fail=%d divergent=%d xmake-timeout=%d missing=%d "
    .. "checkout-mismatch=%d xmake-config-fail=%d xmake-error=%d "
    .. "luamake-timeout=%d copy-error=%d infrastructure=%d timeouts=%d",
  summary.total, summary.xmake_buildable, summary.luamake_built, summary.equivalent,
  summary.incompatible, summary.both_fail, summary.divergent, summary.xmake_timeout,
  summary.missing, summary.checkout_mismatch, summary.config_fail, summary.xmake_error,
  summary.luamake_timeout, summary.copy_error, summary.infrastructure, summary.timeouts))

local out = { "return {" }
for _, result in ipairs(results) do
  out[#out + 1] = string.format(
    "  { name = %q, commit = %q, head = %q, config = %s, build = %s, xmake = %s, "
      .. "luamake = %s, class = %q, note = %q },",
    result.name, result.commit or "", result.head or "",
    tostring(result.config), tostring(result.build), tostring(result.xmake),
    tostring(result.luamake), result.class, result.note or result.luamake_note or "")
end
out[#out + 1] = "}"
util.write_file(workdir .. "/results.lua", table.concat(out, "\n") .. "\n")
print("results written to build/corpus/g5/results.lua")

-- Calibration gate: a campaign where nothing was really built by Xmake is a
-- harness failure, not a corpus result. Zero is the default (a full campaign
-- may legitimately have a shard with no buildable project).
if require_builds > 0 and summary.xmake_buildable < require_builds then
  io.stderr:write(string.format(
    "CALIBRATION FAILED: %d Xmake-buildable project(s), required %d\n",
    summary.xmake_buildable, require_builds))
  os.exit(3)
end
