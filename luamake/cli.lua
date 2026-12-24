-- luamake: command line interface.

local log = require("luamake.log")
local util = require("luamake.util")
local Project = require("luamake.project")
local tasks = require("luamake.tasks")
local version = require("luamake.init").version

local M = {}

local USAGE = [[
luamake ]] .. version .. [[ - a pure-Lua build tool that runs xmake.lua

usage: luamake [options] [task] [targets...]

tasks:
  init      write a new project (--template love-native [dir])
  build     build targets (default)
  run       build and run targets
  test      build and run test targets
  check     parse every Lua source of the targets
  clean     remove build outputs and the cache
  install   copy build outputs into a prefix (default ~/.local)
  uninstall remove installed outputs from a prefix
  package   create build/<name>-<version>.tar.gz
  pkg       package manager (list, install, remove, update, clean)
            and authoring (init [dir] [name] [version], bump [manifest] [part])
  love      LOVE Native project check/build/run/package (experimental, opt-in)
  list      list targets, kinds, deps and files
  graph     print the dependency graph (--dot for graphviz)
  cache     inspect the object cache (stats, list, verify, clean, prune,
            remote-stats, remote-gc)
  help      show this help
  version   print the version

options:
  -P, --project DIR   project directory containing xmake.lua
  -v, --verbose       verbose output
  -F, --force         rebuild even when up to date
  -n, --dry-run       only print what would be done
  -j N                run up to N build processes in parallel
  -k, --keep-going    keep building independent targets after a failure
  -m, --mode NAME     build mode (debug/release/...)
  --key=value         set a project option (e.g. --mode=debug)
  --offline           never touch the network (package resolution)
  --objcache          enable the content-addressed object cache
  --objcache-portable  reuse artifacts across checkouts of the same project
  --no-objcache       disable the object cache for this build
  --objcache-verify=MODE  fast (default) or sha256 artifact verification
  --objcache-budget=N storage budget in bytes (accepts 512M, 2G)
  --objcache-dir=DIR  cache directory (default .luamake/objcache)
  --objcache-stats   print cache hit/miss statistics
  --remote-cache=URL  optional remote object cache (http(s):// or a directory)
  --remote-cache-readonly  only read from the remote cache
  --remote-cache-offline   configure the remote but do not contact it
  --remote-cache-timeout=N seconds per remote transfer (default 5)
  --remote-cache-secret=S shared secret: authenticate every remote object (HMAC)
  --remote-cache-secret-file=F read the shared secret from a file
  --lua-backend=NAME  Lua toolchain for Lua targets: lua (default), luajit or luanc
  --luanc[=PATH]      LuaNC compiler (default: $LUANC or luanc on PATH)
  --luanc-opt=N       optimization level passed to LuaNC (0, 1, 2)
  --luanc-aot=MODE    LuaNC compilation mode (strict or dynamic)
  --luanc-root=DIR   module root passed to LuaNC (default: the entry's directory)
  --prefer-system     use an installed system package before building it
  --repo URL          add a package repository for this invocation
  -h, --help          show this help]]

function M.usage()
  print(USAGE)
end

function M.parse_args(argv)
  local opts = { jobs = 1 }
  local positional = {}
  local i = 1
  while i <= #argv do
    local a = argv[i]
    if a == "-P" or a == "--project" then
      i = i + 1
      opts.project = argv[i]
    elseif a:match("^%-%-project=") then
      opts.project = a:match("=(.*)$")
    elseif a == "-v" or a == "--verbose" then
      opts.verbose = true
    elseif a == "-j" or a == "--jobs" then
      i = i + 1
      opts.jobs = tonumber(argv[i]) or 1
    elseif a:match("^%-j%d+$") then
      opts.jobs = tonumber(a:sub(3))
    elseif a == "-m" or a == "--mode" then
      i = i + 1
      opts.config = opts.config or {}
      opts.config.mode = argv[i]
    elseif a == "--template" then
      i = i + 1
      opts.template = argv[i]
    elseif a == "--name" then
      i = i + 1
      opts.name = argv[i]
    elseif a:match("^%-%-lua%-backend=") then
      local value = a:match("=(.*)$")
      if value ~= "lua" and value ~= "luajit" and value ~= "luanc" then
        error("--lua-backend expects 'lua', 'luajit' or 'luanc'", 0)
      end
      opts.lua_backend = value
    elseif a == "--luanc" then
      opts.luanc = true
    elseif a:match("^%-%-luanc=") then
      opts.luanc = a:match("=(.*)$")
    elseif a:match("^%-%-luanc%-opt=") then
      opts.luanc_opt = a:match("=(.*)$")
    elseif a:match("^%-%-luanc%-aot=") then
      opts.luanc_aot = a:match("=(.*)$")
    elseif a:match("^%-%-luanc%-root=") then
      opts.luanc_root = a:match("=(.*)$")
    elseif a:match("^%-%-[%w_]+=") then
      local k, v = a:match("^%-%-([%w_]+)=(.*)$")
      if k == "platform" then opts.platform = v
      elseif k == "abi" then opts.abi = v
      elseif k == "serial" then opts.serial = v
      elseif k == "timeout" then opts.timeout = tonumber(v) or 0
      elseif k == "out" or k == "output" then opts.out = v
      else
        opts.config = opts.config or {}
        opts.config[k] = v
      end
    elseif a == "--offline" then
      opts.offline = true
    elseif a == "--objcache" then
      opts.objcache = true
    elseif a == "--objcache-portable" then
      opts.objcache = true
      opts.objcache_portable = true
    elseif a == "--no-objcache" then
      opts.no_objcache = true
    elseif a == "--objcache-stats" then
      opts.objcache_stats = true
    elseif a:match("^%-%-objcache%-verify=") then
      local value = a:match("=(.*)$")
      if value ~= "fast" and value ~= "sha256" then
        error("--objcache-verify expects 'fast' or 'sha256'", 0)
      end
      opts.objcache_verify = value
    elseif a:match("^%-%-objcache%-budget=") then
      local value = a:match("=(.*)$")
      local number, suffix = value:match("^(%d+%.?%d*)([kKmMgG]?)$")
      if not number then error("--objcache-budget expects a size (e.g. 512M)", 0) end
      local scale = ({ k = 1024, K = 1024, m = 1024 * 1024, M = 1024 * 1024,
        g = 1024 * 1024 * 1024, G = 1024 * 1024 * 1024 })[suffix] or 1
      opts.objcache_budget = math.floor(tonumber(number) * scale)
    elseif a:match("^%-%-objcache%-dir=") then
      opts.objcache_dir = a:match("=(.*)$")
    elseif a:match("^%-%-remote%-cache=") then
      opts.remote_cache = a:match("=(.*)$")
      opts.objcache = true
    elseif a == "--remote-cache-readonly" then
      opts.remote_cache_readonly = true
    elseif a == "--remote-cache-offline" then
      opts.remote_cache_offline = true
    elseif a:match("^%-%-remote%-cache%-timeout=") then
      opts.remote_cache_timeout = tonumber(a:match("=(.*)$"))
    elseif a:match("^%-%-remote%-cache%-secret=") then
      opts.remote_cache_secret = a:match("=(.*)$")
    elseif a:match("^%-%-remote%-cache%-secret%-file=") then
      local path = a:match("=(.*)$")
      local text = util.read_file(path)
      if not text then error("cannot read remote cache secret file " .. path, 0) end
      opts.remote_cache_secret = util.trim(text)
    elseif a:match("^%-%-remote%-cache%-max%-age=") then
      opts.remote_cache_max_age = tonumber(a:match("=(.*)$"))
    elseif a:match("^%-%-remote%-cache%-budget=") then
      local number, unit = a:match("=(%d+%.?%d*)(%a*)")
      if not number then error("--remote-cache-budget expects a size (e.g. 512M)", 0) end
      local scale = ({ [""] = 1, K = 1024, M = 1024 * 1024, G = 1024 * 1024 * 1024 })
        [unit:upper() or ""]
      if not scale then error("--remote-cache-budget: unknown unit '" .. unit .. "'", 0) end
      opts.remote_cache_budget = math.floor(tonumber(number) * scale)
    elseif a == "--prefer-system" then
      opts.prefer_system = true
    elseif a == "-k" or a == "--keep-going" then
      opts.keep_going = true
    elseif a == "--repo" then
      i = i + 1
      opts.repo = argv[i]
    elseif a == "--platform" then
      i = i + 1
      opts.platform = argv[i]
    elseif a:match("^%-%-platform=") then
      opts.platform = a:match("=(.*)$")
    elseif a == "--abi" then
      i = i + 1
      opts.abi = argv[i]
    elseif a:match("^%-%-abi=") then
      opts.abi = a:match("=(.*)$")
    elseif a == "--serial" then
      i = i + 1
      opts.serial = argv[i]
    elseif a:match("^%-%-serial=") then
      opts.serial = a:match("=(.*)$")
    elseif a == "--timeout" then
      i = i + 1
      opts.timeout = tonumber(argv[i]) or 0
    elseif a:match("^%-%-timeout=") then
      opts.timeout = tonumber(a:match("=(.*)$")) or 0
    elseif a == "--detach" then
      opts.detach = true
    elseif a == "--out" or a == "--output" then
      i = i + 1
      opts.out = argv[i]
    elseif a:match("^%-%-out=") then
      opts.out = a:match("=(.*)$")
    elseif a:match("^%-%-output=") then
      opts.out = a:match("=(.*)$")
    elseif a == "-F" or a == "--force" then
      opts.force = true
    elseif a == "-n" or a == "--dry-run" then
      opts.dry_run = true
    elseif a == "--dot" then
      opts.dot = true
    elseif a == "-h" or a == "--help" then
      opts.help = true
    elseif a == "--version" then
      opts.version = true
    elseif a:sub(1, 1) == "-" then
      error("unknown option '" .. a .. "'", 0)
    else
      positional[#positional + 1] = a
    end
    i = i + 1
  end
  return opts, positional
end

--- Entry point. argv is the standard Lua arg table (argv[1] = first user arg).
function M.run(argv)
  local util = require("luamake.util")
  -- A native LuaMake has no interpreter behind it: register itself so Lua
  -- subprocesses (package install driver, Lua launchers) can re-exec it.
  -- LUA still overrides util.interpreter(), but it must not make a native run
  -- depend on an interpreter it does not need (QA-020: the masked contract
  -- invoked lua5.4 for pkgapp only because LUA was set).
  if arg and arg[-1] == nil and arg[0] then
    util.set_native_self(util.absolute(arg[0]))
  end
  -- Internal mode used by util.lua_runner(): run a Lua file as a program in
  -- this same runtime. It is not part of the user interface.
  if argv[1] == "--run-script" then
    local script = argv[2]
    if not script then
      log.error("--run-script needs a Lua file")
      os.exit(2)
    end
    local script_arg = { [0] = script }
    for index = 3, #argv do script_arg[#script_arg + 1] = argv[index] end
    arg = script_arg
    local chunk, err = loadfile(script)
    if not chunk then
      log.error(tostring(err))
      os.exit(1)
    end
    local ok, run_err = pcall(chunk)
    if not ok then
      log.error(tostring(run_err))
      os.exit(1)
    end
    return
  end
  local ok, opts, positional = pcall(M.parse_args, argv)
  if not ok then
    log.error(opts)
    M.usage()
    os.exit(1)
  end
  log.set_verbose(opts.verbose)

  if opts.version then
    tasks.version()
    return
  end
  if opts.help then
    M.usage()
    return
  end

  local task_name = positional[1] or "build"
  if task_name == "help" then
    M.usage()
    return
  end
  -- Project authoring works without a project: there may be no xmake.lua yet.
  if task_name == "init" then
    tasks.init(positional, opts)
    return
  end
  -- Package authoring works without a project: there may be no xmake.lua yet.
  if task_name == "pkg" and (positional[2] == "init" or positional[2] == "bump") then
    tasks.pkg_author(positional, opts)
    return
  end
  local task = tasks.tasks[task_name]
  if not task then
    log.error("unknown task '" .. task_name .. "'")
    M.usage()
    os.exit(1)
  end

  local args = {}
  for i = 2, #positional do args[#args + 1] = positional[i] end

  local project = Project.new(opts.project or ".", "xmake.lua", opts.config or {})
  local project_ok, err = pcall(function() project:load() end)
  if not project_ok then
    log.error(tostring(err))
    os.exit(1)
  end
  if opts.repo then
    -- --repo is a per-invocation package repository (all tasks, not just pkg).
    -- A relative filesystem path is relative to the caller's cwd, not to the
    -- project directory.
    local url = opts.repo
    if not url:match("^%a[%w+.-]*://") and not util.is_absolute(url) then
      url = util.absolute(url)
    end
    local exists = false
    for _, repo in ipairs(project.repositories) do
      if repo.url == url then exists = true end
    end
    if not exists then project.repositories[#project.repositories + 1] = { url = url } end
  end

  local locked_tasks = {
    build = true, run = true, test = true, clean = true,
    install = true, uninstall = true, package = true, pkg = true, cache = true,
  }
  -- Project-defined tasks (task("check") ...) take precedence over built-ins,
  -- as in Xmake.
  local custom_task = project.task_map[task_name]
  if custom_task then
    local ok, err = pcall(function()
      if custom_task.on_run then custom_task.on_run(custom_task) end
    end)
    if not ok then
      log.error(tostring(err))
      os.exit(1)
    end
    return
  end
  local release
  if locked_tasks[task_name] and not opts.dry_run then
    local ok_lock, lock_err = pcall(function()
      release = require("luamake.lock").acquire(project)
    end)
    if not ok_lock then
      log.error(tostring(lock_err))
      os.exit(1)
    end
  end

  local run_ok, run_err = pcall(task, project, args, opts)
  if release then release() end
  if not run_ok then
    log.error(tostring(run_err))
    os.exit(1)
  end
end

return M
