-- TermLib: optional development tools (widget tree, regions, performance,
-- leaked resources). Nothing here is required at runtime and none of it runs
-- unless an application asks for it.
--
--   local inspect = tui.inspect
--   print(inspect.tree(app.root, { bounds = true, focus = true }))
--   print(inspect.stats(app.root).widgets)
--   inspect.enable_perf(app)   -- then app:draw() records timings
--   print(inspect.perf(app).average)
--   print(inspect.leaks(app).mounted)

local M = {}

--- Depth-first walk over a widget tree (children in order).
function M.walk(root, visit)
  local function step(widget, depth)
    if not widget then return end
    visit(widget, depth)
    for _, child in ipairs(widget.children or {}) do step(child, depth + 1) end
  end
  step(root, 0)
end

local function class_name(widget)
  return widget.__name or (widget.class and widget.class.__name) or "Widget"
end

--- Count widgets by class, focusable/visible widgets and maximum depth.
function M.stats(root)
  local stats = { widgets = 0, focusable = 0, visible = 0, max_depth = 0, by_class = {} }
  M.walk(root, function(widget, depth)
    stats.widgets = stats.widgets + 1
    local name = class_name(widget)
    stats.by_class[name] = (stats.by_class[name] or 0) + 1
    if widget.focusable then stats.focusable = stats.focusable + 1 end
    if widget.visible ~= false and (widget.w or 0) > 0 and (widget.h or 0) > 0 then
      stats.visible = stats.visible + 1
    end
    if depth > stats.max_depth then stats.max_depth = depth end
  end)
  return stats
end

--- Human-readable tree. Options: bounds, focus, max_depth.
function M.tree(root, opts)
  opts = opts or {}
  local lines = {}
  M.walk(root, function(widget, depth)
    if opts.max_depth and depth > opts.max_depth then return end
    local label = class_name(widget)
    if opts.bounds then
      label = label .. string.format(" [%d,%d %dx%d]", widget.x or 0, widget.y or 0,
        widget.w or 0, widget.h or 0)
    end
    if opts.focus and widget.focusable then label = label .. " *" end
    lines[#lines + 1] = string.rep("  ", depth) .. label
  end)
  return table.concat(lines, "\n")
end

--- Invalidation state of an application (full repaint vs region count).
function M.regions(app)
  return {
    full = app.full_dirty and true or false,
    regions = #(app.dirty_regions or {}),
    rects = app.dirty_regions,
  }
end

--- Enable or disable per-frame timing on an application.
function M.enable_perf(app, enabled)
  app.perf_enabled = enabled ~= false
  app.perf = app.perf or { frames = 0, total = 0, max = 0, average = 0, last = 0 }
  return app.perf
end

function M.perf(app)
  return app.perf
end

--- Resources that should have been released: widgets still mounted or
--- effects/resources still registered after a detach/cleanup.
function M.leaks(app)
  local result = { mounted = 0, effects = 0, layers = #(app.layers or {}), widgets = 0 }
  local function visit(widget)
    M.walk(widget, function(w)
      result.widgets = result.widgets + 1
      if w._mounted then result.mounted = result.mounted + 1 end
      result.effects = result.effects + #(w._owned or {})
    end)
  end
  if app.root then visit(app.root) end
  for _, layer in ipairs(app.layers or {}) do visit(layer.widget) end
  return result
end

return M
