-- luamake: custom rule registry.
-- A rule is a named set of per-file / link hooks applied to targets through
-- add_rules("name"). Semantics (documented subset of xmake):
--   * on_build_file(target, sourcefile, opt) runs before a source compiles.
--     Return false to skip the default compile step for that file.
--   * on_plan_file(target, sourcefile, opt) runs at planning time and returns
--     extra link inputs (objects/archives) the rule will produce; they are
--     linked and the rule task is ordered before the link.
--   * on_link(target) runs after the target's objects are linked.
--   * extensions limits on_build_file/on_plan_file to matching extensions.

local M = { registry = {} }

function M.new(name)
  return {
    name = name,
    extensions = nil,
    on_build_file = nil,
    on_plan_file = nil,
    on_link = nil,
    on_load = nil,
  }
end

function M.register(rule)
  if M.registry[rule.name] then
    error("luamake: duplicate rule '" .. tostring(rule.name) .. "'", 2)
  end
  M.registry[rule.name] = rule
  return rule
end

-- Built-in mode rules: modes are handled by the engine itself, so the
-- ubiquitous add_rules("mode.debug", "mode.release") is accepted as a no-op.
for _, name in ipairs({ "mode.debug", "mode.release", "mode.releasedbg", "mode.minsize" }) do
  M.registry[name] = M.new(name)
end

function M.get(name)
  local rule = M.registry[name]
  if not rule then
    error("luamake: unknown rule '" .. tostring(name) .. "'", 2)
  end
  return rule
end

function M.exists(name)
  return M.registry[name] ~= nil
end

return M
