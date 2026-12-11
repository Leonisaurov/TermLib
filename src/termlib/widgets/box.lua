-- TermLib: Box container with optional border, title, padding and layout.
-- Children are stacked along `direction` ("column" by default, or "row").
-- A child with flex > 0 receives a share of the leftover space.

local Widget = require("termlib.widget")

local Box = Widget.extend()
Box.__name = "Box"

local function normalize_padding(p)
  if p == nil then return { l = 0, r = 0, t = 0, b = 0 } end
  if type(p) == "number" then return { l = p, r = p, t = p, b = p } end
  return {
    l = p.l or p.x or p[1] or 0,
    r = p.r or p.x or p[3] or p[1] or 0,
    t = p.t or p.y or p[2] or p[1] or 0,
    b = p.b or p.y or p[4] or p[2] or p[1] or 0,
  }
end

function Box:init(opts)
  opts = opts or {}
  Widget.init(self, opts)
  self.border = opts.border or "none"
  self.title = opts.title
  self.title_align = opts.title_align or "left"
  self.direction = opts.direction or "column"
  self.gap = opts.gap or 0
  self.padding = normalize_padding(opts.padding)
  self.border_style = opts.border_style
  self.title_style = opts.title_style
  self.background = opts.background
end

--- Rect available to children (inside border and padding).
function Box:content_rect()
  local border = self.border ~= "none" and 1 or 0
  local l = self.padding.l + border
  local r = self.padding.r + border
  local t = self.padding.t + border
  local b = self.padding.b + border
  return {
    x = self.x + l,
    y = self.y + t,
    w = math.max(0, self.w - l - r),
    h = math.max(0, self.h - t - b),
  }
end

function Box:preferred_size(max_w, max_h)
  max_w, max_h = max_w or math.huge, max_h or math.huge
  local cr = {
    w = math.max(0, max_w - self.padding.l - self.padding.r - (self.border ~= "none" and 2 or 0)),
    h = math.max(0, max_h - self.padding.t - self.padding.b - (self.border ~= "none" and 2 or 0)),
  }
  local cw, ch = 0, 0
  local count = 0
  for _, child in ipairs(self.children) do
    if child.visible then
      count = count + 1
      local w, h = child:preferred_size(cr.w, cr.h)
      if self.direction == "column" then
        ch = ch + h
        cw = math.max(cw, w)
      else
        cw = cw + w
        ch = math.max(ch, h)
      end
    end
  end
  if count > 1 then
    if self.direction == "column" then
      ch = ch + self.gap * (count - 1)
    else
      cw = cw + self.gap * (count - 1)
    end
  end
  return math.min(max_w, cw + self.padding.l + self.padding.r + (self.border ~= "none" and 2 or 0)),
         math.min(max_h, ch + self.padding.t + self.padding.b + (self.border ~= "none" and 2 or 0))
end

function Box:layout_children()
  local size = require("termlib.size")
  local cr = self:content_rect()
  local children, prefs = {}, {}
  for _, child in ipairs(self.children) do
    if child.visible then
      children[#children + 1] = child
      prefs[#children] = { child:preferred_size(cr.w, cr.h) }
    end
  end
  local n = #children
  if n == 0 then return end

  local vertical = self.direction ~= "row"
  local avail = (vertical and cr.h or cr.w) - self.gap * (n - 1)
  avail = math.max(0, avail)

  local sizes = {}
  local fixed, flex_total = 0, 0
  for i, child in ipairs(children) do
    local pw, ph = prefs[i][1], prefs[i][2]
    local main_pref = vertical and ph or pw
    local spec = vertical and child.height or child.width
    local axis = vertical and "height" or "width"
    local value = size.resolve(spec, avail, main_pref)
    sizes[i] = child:constrain(axis, value, avail)
    fixed = fixed + sizes[i]
    flex_total = flex_total + (child.flex or 0)
  end
  local leftover = math.max(0, avail - fixed)
  if flex_total > 0 and leftover > 0 then
    for i, child in ipairs(children) do
      local f = child.flex or 0
      if f > 0 then
        local extra = math.floor(leftover * f / flex_total)
        local axis = vertical and "height" or "width"
        sizes[i] = child:constrain(axis, sizes[i] + extra, avail)
      end
    end
  end

  local pos = vertical and cr.y or cr.x
  for i, child in ipairs(children) do
    local pw, ph = prefs[i][1], prefs[i][2]
    if vertical then
      local cross_pref = child.align and pw or cr.w
      local width = size.resolve(child.width, cr.w, cross_pref)
      width = child:constrain("width", width, cr.w)
      local x = cr.x
      if child.align == "center" then
        x = cr.x + math.floor((cr.w - width) / 2)
      elseif child.align == "right" then
        x = cr.x + cr.w - width
      end
      child:layout{ x = x, y = pos, w = width, h = sizes[i] }
    else
      local cross_pref = child.align and ph or cr.h
      local height = size.resolve(child.height, cr.h, cross_pref)
      height = child:constrain("height", height, cr.h)
      local y = cr.y
      if child.align == "center" then
        y = cr.y + math.floor((cr.h - height) / 2)
      elseif child.align == "bottom" then
        y = cr.y + cr.h - height
      end
      child:layout{ x = pos, y = y, w = sizes[i], h = height }
    end
    pos = pos + sizes[i] + self.gap
  end
end

function Box:draw(screen)
  screen:push_clip(self.x, self.y, self.w, self.h)
  if self.background then
    screen:fill(self.x, self.y, self.w, self.h, " ", self.background)
  end
  if self.border ~= "none" then
    screen:box(self.x, self.y, self.w, self.h, {
      border = self.border,
      title = self.title,
      title_align = self.title_align,
      style = self:style_of("border", self.border_style),
      title_style = self:style_of("title_accent", self.title_style),
    })
  end
  for _, child in ipairs(self.children) do
    if child.visible and child:in_clip(screen) then child:draw(screen) end
  end
  screen:pop_clip()
end

return Box
