-- LOVE Native task: `luamake love check|build|run|package`.
--
-- It validates the project against the published contract (the Interop
-- agent's LUAMAKE_LOVE.md) and reports the plan. The patched engine, the AOT
-- registry and the packaging belong to the Interop tree; this task never
-- pretends to have built them.

local log = require("luamake.log")
local love = require("luamake.love")

local SUBCOMMANDS = { check = true, build = true, run = true, package = true }

return function(project, args)
  local sub = (args and args[1]) or "check"
  if not SUBCOMMANDS[sub] then
    error("unknown love subcommand '" .. sub .. "' (check, build, run, package)", 0)
  end
  local desc = project.love or {}
  local plan = love.plan({
    game = project:path(desc.game or "."),
    engine = project:path(desc.engine or "deps/love"),
    sdk = project:path(desc.sdk or "compiler/interop"),
  })
  log.info(string.format("love: %s (%s)", plan.game.dir,
    plan.experimental and "experimental, opt-in" or "stable"))
  log.info("  engine: " .. plan.engine)
  log.info("  sdk: " .. plan.sdk)
  log.info(string.format("  modules: %d, edges: %d", #plan.modules, #plan.edges))
  log.info("  targets: " .. table.concat(plan.targets, " -> "))
  local missing = {}
  for _, tool in ipairs(plan.tools or {}) do
    if not tool.found then missing[#missing + 1] = tool.name end
  end
  log.info(string.format("  interop tools: %d/%d found%s", #(plan.tools or {}) - #missing,
    #(plan.tools or {}), #missing > 0 and (" (missing: " .. table.concat(missing, ", ") .. ")") or ""))
  if sub ~= "check" then
    error("love: '" .. sub .. "' needs the native engine and AOT registry from the "
      .. "Interop tree, which are experimental and not integrated here; "
      .. "only 'check' runs on this branch (see docs/love-native.md)", 0)
  end
end
