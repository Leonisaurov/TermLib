-- luamake: tasks (build, run, test, check, clean, install, package, list, graph).

local util = require("luamake.util")
local log = require("luamake.log")
local graph = require("luamake.graph")
local version = require("luamake.init").version

local M = {}

local function select_targets(project, names, all_when_empty)
  if not names or #names == 0 then
    if all_when_empty then return project.targets end
    return project:default_targets()
  end
  local out = {}
  for _, name in ipairs(names) do
    local target = project:get(name)
    if not target then error("unknown target '" .. tostring(name) .. "'", 0) end
    out[#out + 1] = target
  end
  return out
end

local function prepare_packages(project, opts)
  if project._packages_prepared then return end
  project._packages_prepared = true
  local needed = #(project.requires or {}) > 0
  if not needed then
    for _, target in ipairs(project.targets or {}) do
      if #(target.packages or {}) > 0 then needed = true; break end
    end
  end
  if needed then
    require("luamake.package").prepare(project, opts)
  end
end

function M.build(project, args, opts)
  -- A LOVE project builds through the native engine rules, not xmake targets.
  if project.framework == "love" then
    return require("luamake.love_task").execute(project, { "build" }, opts)
  end
  local targets = select_targets(project, args)
  if opts.dry_run then
    for _, target in ipairs(graph.closure(targets, project.target_map)) do
      print("would build " .. target.name .. " (" .. target.kind .. ")")
    end
    return
  end
  prepare_packages(project, opts)
  require("luamake.build").build(project, targets, opts)
end

local function lua_path_for(project, target)
  local dirs = {}
  for _, dir in ipairs(project.includedirs) do dirs[#dirs + 1] = project:path(dir) end
  for _, dir in ipairs(target.includedirs) do dirs[#dirs + 1] = project:path(dir) end
  local parts = {}
  for _, dir in ipairs(dirs) do
    parts[#parts + 1] = dir .. "/?.lua"
    parts[#parts + 1] = dir .. "/?/init.lua"
  end
  if #parts == 0 then return nil end
  return table.concat(parts, ";") .. ";;"
end

local function run_test_target(project, target, opts)
  opts = opts or {}
  local luanc = require("luamake.luanc")
  local backend = luanc.backend_for(target, opts)
  local files
  if target.entryfile then
    files = { target.entryfile }
  else
    files = target.files
  end
  local lua_path = lua_path_for(project, target)
  for _, file in ipairs(files) do
    local cmd = "cd " .. util.shell_quote(project.rootdir) .. " && "
    if luanc.enabled(backend) and file:match("%.lua$") then
      local ctx = luanc.detect(opts)
      -- A test script may load modules at run time: dynamic is the honest
      -- default unless the user asks for strict AOT explicitly.
      local aot = opts.luanc_aot or "dynamic"
      if lua_path then
        cmd = cmd .. "LUA_PATH=" .. util.shell_quote(lua_path) .. " "
      end
      cmd = cmd .. luanc.env_prefix(ctx, { aot = aot })
        .. luanc.command(luanc.argv_run(ctx, file, {}, {
          aot = aot,
          optimize = opts.luanc_opt,
          root = opts.luanc_root or util.absolute(project.rootdir),
        }))
    else
      if lua_path then
        cmd = cmd .. "LUA_PATH=" .. util.shell_quote(lua_path) .. " "
      end
      cmd = cmd .. luanc.runner_for(backend) .. " " .. util.shell_quote(file)
    end
    log.step("test " .. file)
    if not util.exec(cmd) then
      error("test failed: " .. file .. " (target '" .. target.name .. "')", 0)
    end
  end
  log.ok("tests passed for " .. target.name)
end

function M.run(project, args, opts)
  if project.framework == "love" then
    return require("luamake.love_task").execute(project, { "run" }, opts)
  end
  local targets = select_targets(project, args)
  M.build(project, args, opts)
  for _, target in ipairs(targets) do
    local hooks = target.hooks
    if hooks.before_run then project:run_hook(hooks.before_run, target) end
    if target.kind == "binary" then
      local out = project:path(target:output_file())
      log.step("running " .. target.name)
      local entry = target.entryfile or target.files[1] or ""
      local prefix = target.rundir
        and ("cd " .. util.shell_quote(project:path(target.rundir)) .. " && ") or ""
      local runargs = ""
      for _, value in ipairs(target.runargs or {}) do
        runargs = runargs .. " " .. util.shell_quote(tostring(value))
      end
      if hooks.run then
        project:run_hook(hooks.run, target)
      elseif entry:match("%.lua$") then
        local luanc = require("luamake.luanc")
        local backend = luanc.backend_for(target, opts or {})
        local cmd
        if luanc.enabled(backend) then
          local ctx = luanc.detect(opts)
          -- A manifest resolves the require graph against every module root
          -- (the project and each package); `luanc run --root` accepts one.
          local manifest, native_out = luanc.write_manifest(project, target, {
            aot = opts.luanc_aot,
            optimize = opts.luanc_opt,
          })
          if not util.exec(luanc.command(luanc.argv_build(ctx, manifest))) then
            error("LuaNC build failed for target '" .. target.name .. "'", 0)
          end
          cmd = prefix .. util.shell_quote(native_out) .. runargs
        else
          cmd = prefix .. luanc.runner_for(backend)
            .. " " .. util.shell_quote(out) .. runargs
        end
        if not util.exec(cmd) then
          error("target '" .. target.name .. "' exited with an error", 0)
        end
      else
        -- Native binary: execute it directly (xmake semantics), never through
        -- the Lua interpreter. `out` already includes the project directory.
        if not util.exec(prefix .. util.shell_quote(out) .. runargs) then
          error("target '" .. target.name .. "' exited with an error", 0)
        end
      end
    elseif target.kind == "test" then
      run_test_target(project, target, opts)
    elseif hooks.run then
      project:run_hook(hooks.run, target)
    elseif target.kind == "phony" then
      log.warn("target '" .. target.name .. "' has nothing to run")
    else
      log.info(target.name .. " is a library; output at " .. tostring(target:output_file()))
    end
    if hooks.after_run then project:run_hook(hooks.after_run, target) end
  end
end

function M.test(project, args, opts)
  local names = args
  if (not names or #names == 0) and #(project.tests or {}) > 0 then
    -- add_tests() registrations run their command in the project root
    for _, test in ipairs(project.tests) do
      local command = project:expand(test.command)
      local runargs = ""
      for _, value in ipairs(test.runargs or {}) do
        runargs = runargs .. " " .. util.shell_quote(tostring(value))
      end
      log.step("test " .. test.name)
      local cmd = "cd " .. util.shell_quote(project.rootdir) .. " && " .. command .. runargs
      if not util.exec(cmd) then
        error("test failed: " .. test.name, 0)
      end
      log.ok("passed " .. test.name)
    end
    return
  end
  if not names or #names == 0 then
    names = {}
    for _, target in ipairs(project.targets) do
      if target.kind == "test" then names[#names + 1] = target.name end
    end
    if #names == 0 then error("no test targets defined", 0) end
  end
  M.run(project, names, opts)
end

function M.check(project, args, opts)
  local targets = select_targets(project, args, true)
  local count = 0
  for _, target in ipairs(targets) do
    for _, file in ipairs(target.files) do
      if file:match("%.lua$") then
        local ok, err = require("luamake.evaluator").check(project:path(file))
        if not ok then
          error("syntax error in " .. file .. ": " .. tostring(err), 0)
        end
        count = count + 1
      end
    end
  end
  log.ok(count .. " Lua file(s) parse")
end

function M.clean(project, args, opts)
  local targets = select_targets(project, args, true)
  local removed = {}
  for _, target in ipairs(targets) do
    local hook = target.hooks and target.hooks.before_clean
    if hook then project:run_hook(hook, target) end
    local dir = target:outputdir()
    if dir and not removed[dir] then
      removed[dir] = true
      util.remove_all(project:path(dir), project.rootdir)
      log.step("removed " .. dir)
    end
    local after = target.hooks and target.hooks.after_clean
    if after then project:run_hook(after, target) end
  end
  util.remove_all(project:path(".luamake"), project.rootdir)
  log.ok("clean")
end

-- Test and phony targets are build-time only: they have no artifact to
-- install in a prefix (a test target's output is a working directory).
local function installable(target)
  return target.kind ~= "test" and target.kind ~= "phony"
end

local function target_names(args)
  local names = {}
  for index = 2, #args do names[#names + 1] = args[index] end
  return names
end

-- Install path of a target under a prefix: Xmake's set_installdir overrides
-- the default build-relative layout (the artifact keeps its file name).
local function install_relpath(target, out)
  if target.installdir then
    local dir = target.installdir
    local base = out:match("([^/]+)$")
    if dir == "." or dir == "" then return base end
    return (dir:gsub("/+$", "") .. "/" .. base)
  end
  return (out:gsub("^build/", ""))
end

function M.install(project, args, opts)
  local dest = args[1] or (os.getenv("HOME") or ".") .. "/.local"
  local names = target_names(args)
  local targets = select_targets(project, names)
  M.build(project, names, opts)
  for _, target in ipairs(targets) do
    local hook = target.hooks and target.hooks.before_install
    if hook then project:run_hook(hook, target) end
    local out = installable(target) and target:output_file() or nil
    if out and util.exists(project:path(out)) then
      local rel = install_relpath(target, out)
      local dest_path = util.join(dest, rel)
      if util.is_dir(project:path(out)) then
        for _, file in ipairs(util.list_files(project:path(out))) do
          local sub = util.relative(project:path(out), file)
          util.copy_file(file, util.join(dest_path, sub))
        end
      else
        util.copy_file(project:path(out), dest_path)
        if target.kind == "binary" then util.chmod_x(dest_path) end
      end
      log.ok("installed " .. rel .. " -> " .. dest_path)
    end
    local after = target.hooks and target.hooks.after_install
    if after then project:run_hook(after, target) end
  end
end

local PACKAGE_EXCLUDE = {
  [".git"] = true, [".luamake"] = true, [".xmake"] = true,
  ["build"] = true, ["checkpoints"] = true, ["corpus"] = true,
  ["compile_commands.json"] = true, ["__pycache__"] = true,
}

--- Top-level entries of the project that belong in its source archive.
-- Keep this generic: a project's own files must not be omitted just because
-- they are not in a hard-coded list. Generated/cache directories are skipped.
local function package_entries(project)
  local out = util.exec_capture("cd " .. util.shell_quote(project.rootdir)
    .. " && ls -A 2>/dev/null") or ""
  local entries = {}
  for name in out:gmatch("[^\n]+") do
    if name ~= "" and not PACKAGE_EXCLUDE[name]
      and not name:match("%.tar%.gz$") and not name:match("%.py[co]$")
      and not name:match("^%.tmp%-") then
      entries[#entries + 1] = name
    end
  end
  table.sort(entries)
  return entries
end

function M.package(project, args, opts)
  if project.framework == "love" then
    return require("luamake.love_task").execute(project, { "package" }, opts)
  end
  local name = project.name or "project"
  local ver = project.version or "0.0.0"
  local out = "build/" .. name .. "-" .. ver .. ".tar.gz"
  local entries = package_entries(project)
  if #entries == 0 then error("nothing to package", 0) end
  local items = {}
  for _, item in ipairs(entries) do items[#items + 1] = util.shell_quote(item) end
  util.mkdir_p(project:path("build"))
  local cmd = "cd " .. util.shell_quote(project.rootdir) .. " && tar -czf "
    .. util.shell_quote(out)
    .. " --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner --mode=u=rwX,go=rX "
    .. table.concat(items, " ")
  if not util.exec(cmd) then error("tar failed", 0) end
  log.ok("packaged " .. out)
end

--- Remove installed artifacts from a prefix (inverse of `install`).
function M.uninstall(project, args, opts)
  local dest = args[1] or (os.getenv("HOME") or ".") .. "/.local"
  local removed = 0
  -- Without names, remove everything an install could have created.
  for _, target in ipairs(select_targets(project, target_names(args), true)) do
    local out = installable(target) and target:output_file() or nil
    if out then
      local rel = install_relpath(target, out)
      local path = util.join(dest, rel)
      if util.exists(path) then
        util.remove_all(path, dest)
        removed = removed + 1
        log.step("removed " .. path)
      end
    end
  end
  log.ok("uninstalled " .. removed .. " artifact(s) from " .. dest)
end

local function json_targets(project)
  local inspect = require("luamake.inspect")
  local json = require("luamake.json")
  local list = {}
  for _, target in ipairs(project.targets or {}) do
    local rec = inspect.target(project, target.name)
    local out = {}
    for key, value in pairs(rec) do
      out[key] = type(value) == "table" and json.array(value) or value
    end
    list[#list + 1] = out
  end
  return json.array(list)
end

--- Machine-readable project overview (`luamake inspect --json` / `list --json`).
function M.inspect(project, args, opts)
  opts = opts or {}
  local info = require("luamake.inspect")
  local json = require("luamake.json")
  if opts.json then
    local summary = info.project(project)
    local out = {}
    for key, value in pairs(summary) do
      out[key] = type(value) == "table" and json.array(value) or value
    end
    out.targets = json_targets(project)
    out.run_target = info.default_run(project)
    print(json.encode(out))
    return
  end
  local p = info.project(project)
  p.run_target = info.default_run(project)
  print("project: " .. tostring(p.name) .. " " .. tostring(p.version or ""))
  print("root: " .. tostring(p.rootdir))
  print("mode: " .. tostring(p.mode))
  if p.run_target then print("run: " .. p.run_target) end
  print("targets: " .. #p.targets)
  for _, target in ipairs(project.targets) do
    print(string.format("  %-16s %-8s %s", target.name, target.kind or "-",
      target.default and "default" or ""))
  end
end

function M.list(project, args, opts)
  opts = opts or {}
  if opts.json then
    local json = require("luamake.json")
    local info = require("luamake.inspect")
    local summary = info.project(project)
    local out = {}
    for key, value in pairs(summary) do
      out[key] = type(value) == "table" and json.array(value) or value
    end
    out.targets = json_targets(project)
    out.run_target = info.default_run(project)
    print(json.encode(out))
    return
  end
  print(string.format("%-14s %-7s %-8s %s", "TARGET", "KIND", "DEFAULT", "DEPS"))
  for _, target in ipairs(project.targets) do
    print(string.format("%-14s %-7s %-8s %s",
      target.name, target.kind or "-",
      target.default and "yes" or "",
      table.concat(target.deps, ", ")))
    for _, file in ipairs(target.files) do
      print("  " .. file)
    end
  end
end

function M.graph(project, args, opts)
  opts = opts or {}
  if opts.json then
    local json = require("luamake.json")
    local nodes, edges = {}, {}
    for _, target in ipairs(project.targets) do
      nodes[#nodes + 1] = target.name
      for _, dep in ipairs(target.deps) do
        edges[#edges + 1] = { from = target.name, to = dep }
      end
    end
    print(json.encode({
      nodes = json.array(nodes),
      edges = json.array(edges),
    }))
    return
  end
  if opts.dot then
    print("digraph luamake {")
    for _, target in ipairs(project.targets) do
      print(string.format("  %q;", target.name))
      for _, dep in ipairs(target.deps) do
        print(string.format("  %q -> %q;", target.name, dep))
      end
    end
    print("}")
    return
  end
  local function show(target, indent)
    print(indent .. target.name .. " (" .. (target.kind or "?") .. ")")
    for _, dep in ipairs(target.deps) do
      print(indent .. "  <- " .. dep)
    end
  end
  for _, target in ipairs(project.targets) do show(target, "") end
end

function M.version()
  print("luamake " .. version)
end

--- Inspect and maintain the object cache: stats, list, verify, clean, prune.
function M.cache(project, args, opts)
  local objcache = require("luamake.objcache")
  local root = opts.objcache_dir or os.getenv("LUAMAKE_OBJCACHE_DIR") or ".luamake/objcache"
  if not util.is_absolute(root) then root = project:path(root) end
  local cache = objcache.new{
    root = root,
    verify = opts.objcache_verify or os.getenv("LUAMAKE_OBJCACHE_VERIFY") or "fast",
    budget = opts.objcache_budget or tonumber(os.getenv("LUAMAKE_OBJCACHE_BUDGET")) or 0,
  }
  local sub = args[1] or "stats"
  if sub == "stats" then
    local entries = cache:entries()
    local total = 0
    for _, entry in ipairs(entries) do total = total + entry.size end
    print(string.format("root: %s", root))
    print(string.format("entries: %d", #entries))
    print(string.format("size: %d bytes", total))
    if cache.budget > 0 then print(string.format("budget: %d bytes", cache.budget)) end
  elseif sub == "list" then
    for _, entry in ipairs(cache:entries()) do
      print(string.format("%s %8d %s %s", (entry.identity or "?"):sub(1, 16), entry.size,
        os.date("%Y-%m-%d %H:%M:%S", entry.accessed), entry.meta and entry.meta.source or ""))
    end
  elseif sub == "verify" then
    local ok_count, bad = cache:verify_all()
    for _, item in ipairs(bad) do
      print(string.format("bad %s: %s", (item.identity or "?"):sub(1, 16), tostring(item.reason)))
    end
    if #bad > 0 then error(#bad .. " corrupt cache entr(ies)", 0) end
    log.ok(ok_count .. " cache entr(ies) verified")
  elseif sub == "clean" then
    local removed = cache:clean(true)
    log.ok("object cache removed")
  elseif sub == "prune" then
    local removed, freed = cache:enforce_budget()
    log.ok(string.format("pruned %d entr(ies), %d bytes", removed, freed))
  elseif sub == "remote-stats" or sub == "remote-gc" then
    local remote_mod = require("luamake.remote")
    local base = opts.remote_cache or os.getenv("LUAMAKE_REMOTE_CACHE")
    if not base or base == "" then
      error("cache " .. sub .. " needs --remote-cache=DIR", 0)
    end
    if sub == "remote-stats" then
      local stats = remote_mod.remote_stats(base)
      print(string.format("remote: %s", base))
      print(string.format("objects: %d", stats.objects))
      print(string.format("size: %d bytes", stats.bytes))
      if stats.oldest then
        print(string.format("oldest: %s", os.date("%Y-%m-%d %H:%M:%S", stats.oldest)))
        print(string.format("newest: %s", os.date("%Y-%m-%d %H:%M:%S", stats.newest)))
      end
    else
      local max_age = opts.remote_cache_max_age and opts.remote_cache_max_age * 86400
      local result, err = remote_mod.gc_directory(base, {
        max_age = max_age,
        budget = opts.remote_cache_budget or 0,
      })
      if not result then error(err, 0) end
      log.ok(string.format("remote cache: %d object(s), removed %d, freed %d bytes, %d remaining",
        result.objects, result.removed, result.freed, result.remaining))
    end
  else
    error("unknown cache subcommand '" .. sub
      .. "' (stats, list, verify, clean, prune, remote-stats, remote-gc)", 0)
  end
end

--- Package authoring without a project: `pkg init [dir] [name] [version]` and
-- `pkg bump [manifest] [major|minor|patch]`.
function M.pkg_author(positional, opts)
  local pkgtool = require("luamake.pkgtool")
  local sub = positional[2]
  if sub == "init" then
    local dir = positional[3] or "."
    local result, err = pkgtool.init(dir, {
      name = positional[4],
      version = positional[5],
    })
    if not result then error(err, 0) end
    log.ok(string.format("created package %s %s in %s", result.name, result.version, dir))
  elseif sub == "bump" then
    local path = positional[3] or "luamake.pkg"
    local part = positional[4] or "patch"
    local version, err = pkgtool.bump(path, part)
    if not version then error(err, 0) end
    log.ok("version bumped to " .. version)
  end
end

function M.pkg(project, args, opts)  local pkg = require("luamake.package")
  local sub = args[1] or "list"
  if sub == "list" then
    local installed = pkg.list_installed(project)
    if #installed == 0 then print("no packages installed") end
    for _, item in ipairs(installed) do
      print(string.format("%-20s %-10s %s", item.name, item.version, (item.sha256 or ""):sub(1, 16)))
    end
  elseif sub == "install" then
    local spec = args[2]
    if not spec then error("pkg install needs a package name", 0) end
    local name, constraint = pkg.parse_requirement(spec)
    project.requires[#project.requires + 1] = { name = name, constraint = constraint or "*" }
    local packages = pkg.resolve(project, opts)
    log.ok(#packages .. " package(s) resolved")
  elseif sub == "remove" then
    local name = args[2]
    if not name then error("pkg remove needs a package name", 0) end
    local removed = pkg.remove(project, name, args[3])
    log.ok("removed " .. removed .. " package(s)")
  elseif sub == "update" then
    -- Ignore the lock for this resolution but keep the file: a failed update
    -- leaves the previous lockfile intact.
    local resolve_opts = {}
    for key, value in pairs(opts or {}) do resolve_opts[key] = value end
    resolve_opts.ignore_lock = true
    local packages = pkg.resolve(project, resolve_opts)
    log.ok(#packages .. " package(s) updated")
  elseif sub == "clean" then
    util.remove_all(project:path(".luamake/packages"), project.rootdir)
    util.remove_all(project:path(".luamake/downloads"), project.rootdir)
    log.ok("package cache cleaned")
  else
    error("unknown pkg subcommand '" .. sub .. "' (list, install, remove, update, clean)", 0)
  end
end

--- `luamake init [--template lua|love-native] [dir]`: write a new project.
-- There is no xmake.lua yet, so this runs without a project (like pkg init).
function M.init(positional, opts)
  opts = opts or {}
  local template = opts.template or (opts.config or {}).template or "lua"
  local dir = positional[2] or "."
  local name = opts.name or (opts.config or {}).name
  local files
  if template == "love-native" then
    files = require("luamake.love").init_project(dir, { name = name })
  elseif template == "lua" then
    files = require("luamake.templates").create(dir, { name = name, template = template })
  else
    error("unknown init template '" .. tostring(template)
      .. "' (available: lua, love-native)", 0)
  end
  log.ok("created " .. dir .. ": " .. table.concat(files, ", "))
  if template == "love-native" then
    log.info("next: put the patched LOVE source in deps/love, set LUANC_INTEROP_DIR, then luamake love check")
  else
    log.info("next: cd " .. dir .. " && luamake build && luamake run && luamake test")
  end
end

M.tasks = {
  init = M.init,
  build = M.build,
  run = M.run,
  test = M.test,
  check = M.check,
  clean = M.clean,
  install = M.install,
  uninstall = M.uninstall,
  package = M.package,
  pkg = M.pkg,
  cache = M.cache,
  inspect = M.inspect,
  list = M.list,
  graph = M.graph,
  love = function(project, args, opts)
    return require("luamake.love_task").execute(project, args, opts)
  end,
  version = function() M.version() end,
}

return M
