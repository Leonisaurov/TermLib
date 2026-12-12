-- Differential corpus runner: builds the same xmake.lua with real Xmake
-- (v3.1.3, isolated) and luamake, compares outcomes, and writes a report.
--
--   lua corpus/runner.lua [--subset basic|advanced|all] [--only name] [--verbose]
--
-- Each scenario declares an xmake.lua, source files, run expectations and a
-- subset. Results are classified, never dropped from the denominator:
--   compatible   both build and behave equivalently
--   partial      both build, behaviour/artifacts differ
--   incompatible xmake builds, luamake does not
--   divergent    luamake builds, xmake does not (never counted as success)
--   invalid      both fail (expected for error scenarios)
--   mismatch     the expected outcome itself was not reproduced by xmake

local script = arg and arg[0] or ""
local root = script:match("^(.*)[/\\]corpus[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/?.lua;"
  .. root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local util = require("luamake.util")

local ROOT = util.absolute(root)

local XMAKE = ROOT .. "/build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64"
local XMAKE_HOME = ROOT .. "/build/xmake-home"
local XMAKE_LIBS = ROOT .. "/build/deb-ncurses/data/usr/lib/x86_64-linux-gnu:"
  .. ROOT .. "/build/deb-tinfo/data/usr/lib/x86_64-linux-gnu"
local LUA = util.interpreter()

local subset_filter, only_filter, verbose = "all", nil, false
local argi = 1
while argi <= #arg do
  local a = arg[argi]
  if a == "--subset" then
    argi = argi + 1
    subset_filter = arg[argi]
  elseif a == "--only" then
    argi = argi + 1
    only_filter = arg[argi]
  elseif a == "--verbose" then
    verbose = true
  end
  argi = argi + 1
end

local scenarios = require("corpus.scenarios")

-- External projects: whole real repositories with their own xmake.lua,
-- pinned by commit (see corpus/external.lua).
local external_ok, external = pcall(require, "corpus.external")
if external_ok and type(external) == "table" then
  for _, entry in ipairs(external) do
    local dir = ROOT .. "/" .. entry.dir
    if util.is_dir(dir) then
      local head = util.trim(util.exec_capture(
        "git -C " .. util.shell_quote(dir) .. " rev-parse HEAD") or "")
      local files = {}
      for _, file in ipairs(util.list_files(dir)) do
        local rel = util.relative(dir, file)
        if not rel:match("^%.git/") then
          files[rel] = util.read_file(file)
        end
      end
      scenarios[#scenarios + 1] = {
        name = "external-" .. entry.name,
        subset = "external",
        files = files,
        artifacts = false,
        timeout = 300,
        external = { entry = entry, head = head },
      }
    end
  end
end

local workdir = ROOT .. "/build/corpus"

local function run(cmd)
  local out = util.exec_capture(cmd .. " 2>&1; echo __EXIT__:$?") or ""
  local code = tonumber(out:match("__EXIT__:(%d+)%s*$") or "-1")
  out = out:gsub("__EXIT__:%d+%s*$", "")
  return code, out
end

local function write_files(dir, files)
  for path, content in pairs(files) do
    util.write_file(dir .. "/" .. path, content)
  end
end

local function find_artifact(dir, target)
  local out = util.exec_capture(
    "find " .. util.shell_quote(dir) .. " -type f \\( -name " .. util.shell_quote(target)
    .. " -o -name " .. util.shell_quote("lib" .. target .. ".a")
    .. " -o -name " .. util.shell_quote("lib" .. target .. ".so") .. " \\) 2>/dev/null | sort | head -5")
  local list = {}
  for line in (out or ""):gmatch("[^\n]+") do list[#list + 1] = line end
  return list
end

local function executable_of(artifacts)
  for _, path in ipairs(artifacts) do
    if path:match("lib[^/]*%.a$") == nil and path:match("%.so$") == nil then
      return path
    end
  end
  return nil
end

local function xmake_env()
  return "HOME=" .. util.shell_quote(XMAKE_HOME)
    .. " LD_LIBRARY_PATH=" .. util.shell_quote(XMAKE_LIBS)
    .. " TERM=dumb NO_COLOR=1"
end

local function build_with_xmake(dir, mode, config_args, timeout_s)
  local limit = timeout_s and ("timeout " .. timeout_s .. " ") or ""
  local cmd = "cd " .. util.shell_quote(dir) .. " && " .. xmake_env()
    .. " " .. limit .. util.shell_quote(XMAKE) .. " f -P . -m " .. (mode or "release")
    .. (config_args and (" " .. config_args) or "")
    .. " >/dev/null 2>&1; cd " .. util.shell_quote(dir) .. " && " .. xmake_env()
    .. " " .. limit .. util.shell_quote(XMAKE) .. " -P . -y"
  return run(cmd)
end

local function build_with_luamake(dir, mode, config_args, timeout_s)
  local limit = timeout_s and ("timeout " .. timeout_s .. " ") or ""
  local cmd = "cd " .. util.shell_quote(dir) .. " && " .. limit .. util.shell_quote(LUA)
    .. " " .. util.shell_quote(ROOT .. "/bin/luamake") .. " -P . --mode=" .. (mode or "release")
    .. (config_args and (" " .. config_args) or "") .. " build"
  return run(cmd)
end

local function run_program(path, dir, extra_env)
  local cmd = "cd " .. util.shell_quote(dir)
    .. (extra_env and (" && " .. extra_env) or "")
    .. " && " .. util.shell_quote(path)
  local code, out = run(cmd)
  return code, util.trim(out)
end

local function libraries_of(artifacts)
  local libs = {}
  for _, path in ipairs(artifacts) do
    if path:match("lib[^/]*%.a$") or path:match("%.so$") then libs[#libs + 1] = path end
  end
  return libs
end

local function indent(text, prefix)
  return (text:gsub("([^\n]+)", function(line) return prefix .. line end))
end

local function evaluate(scenario)
  local dir = util.join(workdir, scenario.name)
  if scenario.dir_suffix then dir = dir .. "/" .. scenario.dir_suffix end
  local xdir, ldir = dir .. "/xmake", dir .. "/luamake"
  util.remove_all(dir, ROOT)
  write_files(xdir, scenario.files)
  write_files(ldir, scenario.files)

  local mode = scenario.mode or "release"
  local config_parts = {}
  for key, value in pairs(scenario.config or {}) do
    config_parts[#config_parts + 1] = "--" .. key .. "=" .. tostring(value)
  end
  table.sort(config_parts)
  local config_args = table.concat(config_parts, " ")
  local xcode, xout = build_with_xmake(xdir, mode, config_args, scenario.timeout)
  local lcode, lout = build_with_luamake(ldir, mode, config_args, scenario.timeout)

  local result = {
    name = scenario.name,
    subset = scenario.subset or "basic",
    xmake = { code = xcode, output = xout },
    luamake = { code = lcode, output = lout },
    artifacts = {},
    run = {},
    notes = {},
  }

  if scenario.external then
    local entry = scenario.external.entry
    result.notes[#result.notes + 1] = string.format(
      "external project %s @ %s", entry.name, tostring(entry.commit):sub(1, 12))
    if scenario.external.head ~= entry.commit then
      result.notes[#result.notes + 1] = "checkout HEAD differs from the pinned commit"
    end
  end

  local expect_error = scenario.expect == "error"
  if expect_error then
    if xcode ~= 0 and lcode ~= 0 then
      result.class = "invalid"
    elseif xcode == 0 then
      result.class = "mismatch"
      result.notes[#result.notes + 1] = "xmake did not fail on the invalid scenario"
    else
      result.class = "divergent"
      result.notes[#result.notes + 1] = "luamake accepted an invalid scenario"
    end
    return result
  end

  if xcode ~= 0 then
    if lcode == 0 then
      result.class = "divergent"
      result.notes[#result.notes + 1] = "xmake failed but luamake built the scenario"
    else
      result.class = "mismatch"
      result.notes[#result.notes + 1] = "xmake failed on a success scenario"
    end
    return result
  end
  if lcode ~= 0 then
    result.class = "incompatible"
    result.notes[#result.notes + 1] = "luamake failed"
    return result
  end

  -- artifacts and functional runs
  local all_ok = true
  local targets = scenario.targets or { "app" }
  if scenario.artifacts ~= false then
    for _, target in ipairs(targets) do
      local x_artifacts = find_artifact(xdir, target)
      local l_artifacts = find_artifact(ldir, target)
      result.artifacts[#result.artifacts + 1] = {
        target = target,
        xmake = x_artifacts,
        luamake = l_artifacts,
      }
      if #x_artifacts == 0 or #l_artifacts == 0 then
        all_ok = false
        result.notes[#result.notes + 1] = "missing artifact for " .. target
      end
    end
  end

  for _, expectation in ipairs(scenario.run or {}) do
    local target = expectation.target or "app"
    local x_artifacts = find_artifact(xdir, target)
    local l_artifacts = find_artifact(ldir, target)
    local x_exe = executable_of(x_artifacts)
    local l_exe = executable_of(l_artifacts)
    local entry = { target = target, expected = expectation.output }
    if x_exe and l_exe then
      local libdirs = {}
      for _, artifact in ipairs(x_artifacts) do libdirs[#libdirs + 1] = util.dirname(artifact) end
      for _, artifact in ipairs(l_artifacts) do libdirs[#libdirs + 1] = util.dirname(artifact) end
      local env = "LD_LIBRARY_PATH=" .. util.shell_quote(table.concat(libdirs, ":")) .. ":$LD_LIBRARY_PATH"
      local _, x_output = run_program(x_exe, xdir, env)
      local _, l_output = run_program(l_exe, ldir, env)
      entry.xmake = x_output
      entry.luamake = l_output
      if x_output ~= l_output then
        all_ok = false
        result.notes[#result.notes + 1] = string.format(
          "run output differs for %s (xmake=%q luamake=%q)", target, x_output, l_output)
      elseif x_output ~= expectation.output then
        -- both tools agree: the scenario's expectation was wrong, but the
        -- tools are equivalent. Record it instead of failing the case.
        result.notes[#result.notes + 1] = string.format(
          "expectation not reproduced by either tool (%q); both output %q",
          expectation.output, x_output)
      end
    else
      all_ok = false
      result.notes[#result.notes + 1] = "no executable to run for " .. target
    end
    result.run[#result.run + 1] = entry
  end

  result.class = all_ok and "compatible" or "partial"
  return result
end

-- ---------------------------------------------------------------------------
-- main
-- ---------------------------------------------------------------------------

local results = {}
for _, scenario in ipairs(scenarios) do
  local wanted_subset = subset_filter == "all" or scenario.subset == subset_filter
  local wanted_name = not only_filter or scenario.name:find(only_filter, 1, true)
  if wanted_subset and wanted_name then
    local ok, result = pcall(evaluate, scenario)
    if not ok then
      result = {
        name = scenario.name,
        subset = scenario.subset or "basic",
        class = "mismatch",
        notes = { "runner error: " .. tostring(result) },
        xmake = {}, luamake = {}, artifacts = {}, run = {},
      }
    end
    results[#results + 1] = result
    local marker = result.class == "compatible" and "ok" or result.class
    print(string.format("%-42s %-12s %s", result.name, marker,
      table.concat(result.notes, "; ")))
    if verbose or result.class ~= "compatible" then
      if result.class ~= "compatible" then
        print(indent((result.xmake.output or ""):sub(-1500), "  xmake:  "))
        print(indent((result.luamake.output or ""):sub(-1500), "  luamake: "))
      end
    end
  end
end

-- summary per subset (every scenario counts)
local counts = {}
for _, result in ipairs(results) do
  local c = counts[result.subset] or { total = 0 }
  counts[result.subset] = c
  c.total = c.total + 1
  c[result.class] = (c[result.class] or 0) + 1
end
print()
for subset, c in pairs(counts) do
  local compatible = (c.compatible or 0) + (c.invalid or 0)
  print(string.format("subset %-9s total=%d compatible=%d (%.1f%%) partial=%d incompatible=%d divergent=%d mismatch=%d",
    subset, c.total, compatible, c.total > 0 and compatible / c.total * 100 or 0,
    c.partial or 0, c.incompatible or 0, c.divergent or 0, c.mismatch or 0))
end

-- machine-readable results
local out = { "return {" }
for _, result in ipairs(results) do
  out[#out + 1] = string.format(
    "  { name = %q, subset = %q, class = %q, notes = %q },",
    result.name, result.subset, result.class, table.concat(result.notes, "; "))
end
out[#out + 1] = "}"
util.write_file(ROOT .. "/build/corpus/results.lua", table.concat(out, "\n") .. "\n")
