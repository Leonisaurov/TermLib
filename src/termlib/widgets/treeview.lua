-- TermLib: TreeView.
-- nodes = { { text = "root", children = { { text = "child" } } }, ... }
-- Up/Down move, Right expands, Left collapses, Enter selects.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local TreeView = Widget.extend()
TreeView.__name = "TreeView"

function TreeView:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.nodes = opts.nodes or {}
  self.selected = opts.selected or 1
  self.offset = 1
  self.on_select = opts.on_select
  self.on_change = opts.on_change
  self.on_expand = opts.on_expand
  self.expanded_marker = opts.expanded_marker or "▾ "
  self.collapsed_marker = opts.collapsed_marker or "▸ "
  self.leaf_marker = opts.leaf_marker or "  "
  self.focusable = true
  self:_flatten()
end

function TreeView:_flatten()
  local rows = {}
  local function walk(nodes, depth, parent)
    for _, node in ipairs(nodes) do
      rows[#rows + 1] = { node = node, depth = depth, parent = parent }
      if node.expanded and self:child_count(node) > 0 then
        walk(self:children_of(node), depth + 1, node)
      end
    end
  end
  walk(self.nodes, 0, nil)
  self.rows = rows
  self.selected = math.max(1, math.min(self.selected, math.max(1, #rows)))
end

--- Children of a node: a plain array, or a function evaluated once on first
-- expansion (lazy trees keep a million-node source out of memory).
function TreeView:children_of(node)
  local children = node.children
  if type(children) == "function" then
    if node._children == nil then
      local ok, result = pcall(children, node)
      node._children = ok and result or {}
      if self.on_expand then self.on_expand(node, node._children) end
    end
    return node._children
  end
  return children or {}
end

function TreeView:child_count(node)
  if type(node.children) == "function" then
    -- A lazy node is expandable until proven empty; expanding evaluates it.
    if node._children == nil then return 1 end
    return #node._children
  end
  return node.children and #node.children or 0
end

--- Drop cached lazy children of a node so the next expansion re-evaluates.
function TreeView:forget(node)
  if not node then return end
  node._children = nil
  self:_flatten()
  self:invalidate()
end

function TreeView:set_nodes(nodes)
  self.nodes = nodes or {}
  self.selected = 1
  self.offset = 1
  self:_flatten()
  self:invalidate()
end

function TreeView:selected_row()
  return self.rows[self.selected]
end

function TreeView:preferred_size(max_w, max_h)
  local w, h = 0, math.max(1, #self.rows)
  for _, row in ipairs(self.rows) do
    w = math.max(w, row.depth * 2 + unicode.strwidth(row.node.text or "") + 2)
  end
  return math.min(w, max_w or math.huge), math.min(h, max_h or math.inf or math.huge)
end

function TreeView:on_key(event)
  local row = self:selected_row()
  if not row then return false end
  local node = row.node
  if event.key == "up" then
    self.selected = math.max(1, self.selected - 1)
  elseif event.key == "down" then
    self.selected = math.min(#self.rows, self.selected + 1)
  elseif event.key == "pageup" then
    self.selected = math.max(1, self.selected - math.max(1, self.h))
  elseif event.key == "pagedown" then
    self.selected = math.min(#self.rows, self.selected + math.max(1, self.h))
  elseif event.key == "home" then
    self.selected = 1
  elseif event.key == "end" then
    self.selected = #self.rows
  elseif event.key == "right" then
    if self:child_count(node) > 0 then
      if not node.expanded then
        node.expanded = true
        self:_flatten()
      else
        self.selected = self.selected + 1
      end
    end
  elseif event.key == "left" then
    if node.expanded then
      node.expanded = false
      self:_flatten()
    elseif row.parent then
      for i, r in ipairs(self.rows) do
        if r.node == row.parent then self.selected = i; break end
      end
    end
  elseif event.key == "enter" then
    if self:child_count(node) > 0 then
      node.expanded = not node.expanded
      self:_flatten()
    end
    if self.on_select then self.on_select(node, self.selected) end
    return true
  else
    return false
  end
  if self.on_change then
    local current = self:selected_row()
    self.on_change(current and current.node, self.selected)
  end
  self:invalidate()
  return true
end

function TreeView:on_mouse(event)
  if event.button == "wheel_up" then
    self.selected = math.max(1, self.selected - 1)
    return true
  elseif event.button == "wheel_down" then
    self.selected = math.min(#self.rows, self.selected + 1)
    return true
  elseif event.button == "left" and event.action == "press" then
    local index = self.offset + (event.y - self.y)
    if self.rows[index] then
      self.selected = index
      local node = self.rows[index].node
      if self:child_count(node) > 0 then
        node.expanded = not node.expanded
        self:_flatten()
      end
      if self.on_select then self.on_select(node, index) end
      self:invalidate()
    end
    return true
  end
  return false
end

function TreeView:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  if self.selected < self.offset then self.offset = self.selected end
  if self.selected >= self.offset + self.h then self.offset = self.selected - self.h + 1 end
  self.offset = math.max(1, math.min(self.offset, math.max(1, #self.rows - self.h + 1)))

  for i = 0, self.h - 1 do
    local index = self.offset + i
    local row = self.rows[index]
    if not row then break end
    local node = row.node
    local marker = self.leaf_marker
    if self:child_count(node) > 0 then
      marker = node.expanded and self.expanded_marker or self.collapsed_marker
    end
    local line = string.rep("  ", row.depth) .. marker .. (node.text or "")
    local selected = index == self.selected
    local role = selected and (self.focused and "tree_selected_focused" or "tree_selected") or "tree"
    screen:print(self.x, self.y + i, unicode.fit(line, self.w), self:style_of(role))
  end
end

return TreeView
