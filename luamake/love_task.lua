-- LOVE Native task: `luamake love check|build|run|package`, and the same
-- through `luamake build|run|package` when the project sets the framework
-- (set_framework("love") in xmake.lua).
--
-- The contract is LUAMAKE_LOVE.md (Interop tree).  LuaMake owns discovery,
-- validation, the manifest, the module graph, the orchestration and
-- diagnostics; the native engine, the AOT registry generator and the
-- packaging scripts are the Interop SDK's tools, called from here
-- (`love_native_build.sh`, `love_aot.lua`, `package_love_native*.sh`).

local log = require("luamake.log")
local love = require("luamake.love")

local M = {}

local SUBCOMMANDS = { check = true, build = true, run = true, package = true }

--- The plan of the project's LOVE description (xmake.lua love_project{}).
function M.plan(project, opts)
  opts = opts or {}
  local desc = project.love or {}
  local platform = opts.platform or (opts.config and opts.config.platform)
  return love.plan({
    game = project:path(desc.game or "."),
    engine = project:path(desc.engine or "deps/love"),
    sdk = desc.sdk and project:path(desc.sdk) or nil,
    build_dir = desc.build_dir and project:path(desc.build_dir) or nil,
    platform = platform,
  })
end

local function report(plan)
  local platform = plan.platform or plan.host.os
  log.info(string.format("love: %s (experimental, opt-in; platform %s)", plan.game.dir, platform))
  log.info("  engine: " .. plan.engine)
  log.info("  sdk: " .. plan.sdk
    .. (plan.sdk_info and plan.sdk_info.sdk_version
      and (" (sdk " .. plan.sdk_info.sdk_version .. ")") or ""))
  log.info("  build: " .. plan.build_dir)
  log.info(string.format("  host: %s-%s", plan.host.os, plan.host.arch))
  if platform == "android" then
    local cfg = plan.android_config or {}
    log.info(string.format("  android: %s %s (minSdk %s, targetSdk %s, compileSdk %s, %s)",
      tostring(cfg.name or "?"), tostring(cfg.application_id or "(application id missing)"),
      tostring(cfg.min_sdk or 21), tostring(cfg.target_sdk or 34),
      tostring(cfg.compile_sdk or 34), tostring(cfg.orientation or "landscape")))
    if plan.android_tools then
      local at = plan.android_tools
      log.info(string.format("  android tools: sdk=%s ndk=%s build-tools=%s",
        tostring(at.sdk or "(missing)"), tostring(at.ndk or "(missing)"),
        tostring(at.build_tools or "(missing)")))
    end
  end
  log.info(string.format("  abi: %s (runtime %s)", tostring(plan.abi),
    tostring(plan.runtime_signature or "unknown")))
  log.info(string.format("  modules: %d, edges: %d", #plan.modules, #plan.edges))
  log.info("  targets: " .. table.concat(plan.targets, " -> "))
  local tools = plan.tools or {}
  local missing = {}
  for _, tool in ipairs(tools) do
    if not tool.found then missing[#missing + 1] = tool.name end
  end
  log.info(string.format("  interop tools: %d/%d found%s", #tools - #missing, #tools,
    #missing > 0 and (" (missing: " .. table.concat(missing, ", ") .. ")") or ""))
end

local function log_artifact(plan, artifact)
  if artifact and artifact.platform == "android" then
    for _, entry in ipairs(artifact.apks or {}) do
      log.ok("android apk (" .. entry.abi .. ", " .. tostring(artifact.mode or "debug") .. "): " .. entry.apk)
      if entry.sha256 then log.info("  sha256: " .. entry.sha256) end
      log.info("  metadata: " .. tostring(entry.metadata or "?"))
      log.info("  registry: " .. tostring(entry.registry or "?"))
    end
    return
  end
  log.ok("executable: " .. artifact.executable)
  log.ok("registry: " .. artifact.registry)
end

--- Run a LOVE subcommand.  Returns the artifact for build/run/package.
function M.execute(project, args, opts)
  opts = opts or {}
  local sub = (args and args[1]) or "check"
  if not SUBCOMMANDS[sub] then
    error("unknown love subcommand '" .. sub .. "' (check, build, run, package)", 0)
  end
  local plan = M.plan(project, opts)
  report(plan)

  if sub == "check" then
    love.check(plan, { abi = opts.abi })
    if plan.platform == "android" then
      log.ok("check: Android LÖVE Native project, engine, SDK, ABI and Android toolchain are valid ("
        .. tostring(plan.abi) .. ")")
    else
      log.ok("check: project, engine, SDK and ABI are valid (" .. tostring(plan.abi) .. ")")
    end
    return plan
  end

  log.step("compiling the AOT registry (" .. #plan.modules .. " game modules)")
  local artifact = love.build(plan, { jobs = opts.jobs, abi = opts.abi,
    mode = opts.config and opts.config.mode, require_toolchain = opts.require_toolchain })
  log_artifact(plan, artifact)

  if sub == "build" then return artifact end

  if sub == "run" then
    local ok, code = love.run(plan, artifact, {
      args = opts.args, abi = opts.abi, serial = opts.serial,
      timeout = opts.timeout, detach = opts.detach,
      require_toolchain = opts.require_toolchain,
    })
    if not ok then error("love: the game exited with status " .. tostring(code), 0) end
    return artifact
  end

  if sub == "package" then
    local out = love.package(plan, artifact, { out = opts.out,
      require_toolchain = opts.require_toolchain })
    log.ok("package: " .. out)
    return artifact
  end
end

return M
