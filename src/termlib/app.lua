-- TermLib: application runner.
-- Owns the terminal, the double screen buffer, focus management, layers
-- (z-order), dirty regions, mouse capture, the event loop and timers.

local ansi = require("termlib.ansi")
local caps = require("termlib.caps")
local Screen = require("termlib.screen")
local Terminal = require("termlib.terminal")
local Parser = require("termlib.input").Parser
local Timers = require("termlib.event").timers
local theme = require("termlib.theme")

local App = {}
App.__index = App

function App.new(opts)
  opts = opts or {}
  local self = setmetatable({}, App)
  self.terminal = opts.terminal or Terminal.new()
  self.theme = theme.merge(opts.theme)
  self.root = nil
  self.layers = {}
  self.running = false
  self.dirty = true
  self.full_dirty = true
  self.dirty_regions = {}
  self.focusables = {}
  self.focus_index = 0
  self.mouse_capture = nil
  self.timers = Timers()
  self.parser = Parser.new()
  self.quit_on_ctrl_c = opts.quit_on_ctrl_c ~= false
  self.mouse = opts.mouse or false
  self.caps = opts.caps or caps.detect()
  self.focused = true
  self.on_quit = opts.on_quit
  self.on_key = opts.on_key
  self.on_focus = opts.on_focus
  self.on_resize = opts.on_resize
  self.screen = nil
  self.front = nil
  self.last_plain = nil
  self.width, self.height = 0, 0
  return self
end

-- ---------------------------------------------------------------------------
-- root, layers
-- ---------------------------------------------------------------------------

--- Set the root widget (it fills the whole terminal).
function App:set_root(widget)
  if self.root and self.root ~= widget then self.root:detach() end
  self.root = widget
  widget:attach(self)
  self:relayout()
  return widget
end

--- Push a layer above the root (dialog, menu, tooltip, floating window).
-- opts.modal (default true) traps focus and keys in the layer.
-- opts.focus (default true) focuses its first focusable widget.
function App:push_layer(widget, opts)
  opts = opts or {}
  local layer = {
    widget = widget,
    modal = opts.modal ~= false,
    focus = opts.focus ~= false,
    saved_focus = self:get_focused(),
  }
  widget:attach(self)
  self.layers[#self.layers + 1] = layer
  self:relayout()
  if layer.focus then
    local list = {}
    widget:collect_focusables(list)
    if #list > 0 then
      for i, w in ipairs(self.focusables) do
        if w == list[1] then self:set_focus(i); break end
      end
    end
  end
  self:invalidate()
  return layer
end

--- Remove a layer (topmost match) and restore the previous focus.
function App:pop_layer(widget)
  for i = #self.layers, 1, -1 do
    local layer = self.layers[i]
    if not widget or layer.widget == widget then
      table.remove(self.layers, i)
      layer.widget:detach()
      self:relayout()
      if layer.saved_focus then
        for j, w in ipairs(self.focusables) do
          if w == layer.saved_focus then self:set_focus(j); break end
        end
      end
      self:invalidate()
      return layer
    end
  end
end

function App:top_layer()
  return self.layers[#self.layers]
end

function App:close_all_layers()
  for i = #self.layers, 1, -1 do
    self.layers[i].widget:detach()
  end
  self.layers = {}
end

-- ---------------------------------------------------------------------------
-- invalidation
-- ---------------------------------------------------------------------------

function App:invalidate()
  self.full_dirty = true
  self.dirty = true
end

--- Replace the theme (merged over the defaults) and repaint.
function App:set_theme(overrides)
  self.theme = theme.merge(overrides)
  self:invalidate()
end

--- Mark a screen rectangle for repaint (expanded by one cell for wide chars
-- and borders; falls back to a full repaint when regions pile up).
function App:invalidate_rect(x, y, w, h)
  if w <= 0 or h <= 0 then return end
  if self.full_dirty then return end
  x = math.max(1, x - 1)
  y = math.max(1, y - 1)
  w = math.min(self.width - x + 1, w + 2)
  h = math.min(self.height - y + 1, h + 2)
  local regions = self.dirty_regions
  for i, r in ipairs(regions) do
    if not (x > r.x + r.w - 1 or x + w - 1 < r.x or y > r.y + r.h - 1 or y + h - 1 < r.y) then
      local nx, ny = math.min(x, r.x), math.min(y, r.y)
      local nr = math.max(x + w, r.x + r.w)
      local nb = math.max(y + h, r.y + r.h)
      regions[i] = { x = nx, y = ny, w = nr - nx, h = nb - ny }
      self.dirty = true
      return
    end
  end
  if #regions >= 16 then
    self:invalidate()
    return
  end
  regions[#regions + 1] = { x = x, y = y, w = w, h = h }
  self.dirty = true
end

function App:invalidate_widget(widget)
  if widget.w and widget.h and widget.w > 0 and widget.h > 0 then
    self:invalidate_rect(widget.x, widget.y, widget.w, widget.h)
  else
    self:invalidate()
  end
end

-- ---------------------------------------------------------------------------
-- layout and focus
-- ---------------------------------------------------------------------------

--- Recompute terminal size, buffers and widget layout.
function App:relayout()
  local w, h = self.terminal:size()
  self.width, self.height = w, h
  self.screen = Screen.new(w, h)
  self.front = Screen.new(w, h)
  local rect = { x = 1, y = 1, w = w, h = h }
  if self.root then self.root:layout(rect) end
  for _, layer in ipairs(self.layers) do layer.widget:layout(rect) end
  self.full_dirty = true
  self.dirty = true
  self:refresh_focusables()
end

function App:collect_focusables()
  local list = {}
  local top_modal
  for i = #self.layers, 1, -1 do
    if self.layers[i].modal then top_modal = self.layers[i]; break end
  end
  if top_modal then
    top_modal.widget:collect_focusables(list)
  else
    if self.root then self.root:collect_focusables(list) end
    for _, layer in ipairs(self.layers) do layer.widget:collect_focusables(list) end
  end
  return list
end

function App:refresh_focusables()
  local prev = self.focusables[self.focus_index]
  self.focusables = self:collect_focusables()
  local index
  if prev then
    for i, w in ipairs(self.focusables) do
      if w == prev then index = i; break end
    end
  end
  if not index then
    index = #self.focusables > 0 and math.min(math.max(self.focus_index, 1), #self.focusables) or 0
  end
  self:set_focus(index)
end

function App:set_focus(index)
  local old = self.focusables[self.focus_index]
  self.focus_index = index or 0
  for i, w in ipairs(self.focusables) do
    w.focused = (i == self.focus_index)
  end
  local new = self.focusables[self.focus_index]
  if old and old ~= new then self:invalidate_widget(old) end
  if new then self:invalidate_widget(new) end
end

function App:get_focused()
  return self.focusables[self.focus_index]
end

function App:focus_next(dir)
  local n = #self.focusables
  if n == 0 then return end
  local i = self.focus_index
  if i == 0 then
    i = 1
  else
    i = ((i - 1 + (dir or 1)) % n) + 1
  end
  self:set_focus(i)
end

function App:focus_widget(widget)
  for i, w in ipairs(self.focusables) do
    if w == widget then
      self:set_focus(i)
      return
    end
  end
end

-- ---------------------------------------------------------------------------
-- mouse capture
-- ---------------------------------------------------------------------------

--- Route all mouse events to widget until release (for drags).
function App:capture_mouse(widget)
  self.mouse_capture = widget
end

function App:release_mouse()
  self.mouse_capture = nil
end

-- ---------------------------------------------------------------------------
-- timers
-- ---------------------------------------------------------------------------

function App:after(ms, fn) return self.timers:after(ms, fn) end
function App:every(ms, fn) return self.timers:every(ms, fn) end
function App:cancel(id) return self.timers:cancel(id) end

function App:quit()
  self.running = false
end

--- Copy text to the terminal clipboard with OSC 52. Only writes when the
-- policy allows it (termlib.caps osc52 == "allow"); returns true when sent.
-- The terminal may still ignore the request or ask the user.
function App:copy(text)
  if not self.caps or self.caps.osc52 ~= "allow" then return false end
  if self.terminal.plain then return false end
  self.terminal:write(ansi.osc52(text))
  self.terminal:flush()
  return true
end

-- ---------------------------------------------------------------------------
-- drawing
-- ---------------------------------------------------------------------------

function App:draw_tree(screen)
  if self.root then self.root:draw(screen) end
  for _, layer in ipairs(self.layers) do
    if layer.widget.visible then layer.widget:draw(screen) end
  end
end

--- Attach a command registry (termlib.commands) for global shortcuts.
function App:set_commands(commands)
  self.commands = commands
  return self
end

function App:draw()
  if not self.screen then return end
  local started = self.perf_enabled and os.clock() or nil
  local plain = self.terminal.plain
  if self.full_dirty or plain then
    self.screen:clear()
    self:draw_tree(self.screen)
    if plain then
      self.last_plain = self.screen:to_string()
    else
      self.terminal:write(self.screen:render(self.front))
      self.terminal:flush()
    end
    self.screen, self.front = self.front, self.screen
    self.full_dirty = false
  elseif #self.dirty_regions > 0 then
    local regions = self.dirty_regions
    for _, r in ipairs(regions) do
      self.screen:fill(r.x, r.y, r.w, r.h, " ", "")
    end
    for _, r in ipairs(regions) do
      self.screen:push_clip(r.x, r.y, r.w, r.h)
      self:draw_tree(self.screen)
      self.screen:pop_clip()
    end
    self.terminal:write(self.screen:render(self.front, regions))
    self.terminal:flush()
    for _, r in ipairs(regions) do
      self.front:copy_region_from(self.screen, r.x, r.y, r.w, r.h)
    end
  end
  self.dirty_regions = {}
  self.dirty = false
  if started then
    local elapsed = os.clock() - started
    local perf = self.perf
    perf.last = elapsed
    perf.frames = perf.frames + 1
    perf.total = perf.total + elapsed
    perf.max = math.max(perf.max, elapsed)
    perf.average = perf.total / perf.frames
  end
end

-- ---------------------------------------------------------------------------
-- events
-- ---------------------------------------------------------------------------

--- Capture phase (root -> target's parent), then the target bubble phase.
function App:dispatch_to(target, event)
  local chain = {}
  local w = target
  while w do
    chain[#chain + 1] = w
    w = w.parent
  end
  for i = #chain, 2, -1 do
    if chain[i]:on_capture(event) then return true end
  end
  return target:handle(event)
end

--- Topmost widget under a screen position.
function App:hit_test(x, y)
  for i = #self.layers, 1, -1 do
    local hit = self.layers[i].widget:find_at(x, y)
    if hit then return hit end
  end
  if self.root then return self.root:find_at(x, y) end
  return nil
end

function App:dispatch(event)
  if event.type == "key" then
    if self.quit_on_ctrl_c and event.ctrl and event.key == "c" then
      self:quit()
      return
    end
    -- Escape is offered to the top modal layer first (dialogs close even when
    -- a child widget such as a list has focus).
    if event.key == "escape" then
      local layer = self:top_layer()
      if layer and layer.modal and layer.widget:handle(event) then return end
    end
    -- Global shortcuts run before focused widgets: only explicitly bound
    -- chords are intercepted (see termlib.commands).
    if self.commands and self.commands:handle(event) then return end
    local focused = self:get_focused()
    local handled = focused and self:dispatch_to(focused, event)
    if not handled then
      if event.key == "tab" then
        self:focus_next(event.shift and -1 or 1)
      elseif event.key == "backtab" then
        self:focus_next(-1)
      elseif self.on_key then
        self.on_key(event)
      end
    end
  elseif event.type == "mouse" then
    local target = self.mouse_capture or self:hit_test(event.x, event.y)
    if target then
      if event.action == "press" and target.focusable and not self.mouse_capture then
        self:focus_widget(target)
      end
      self:dispatch_to(target, event)
    end
    if self.mouse_capture and event.action == "release" then
      self:release_mouse()
    end
  elseif event.type == "paste" then
    local focused = self:get_focused()
    if focused then self:dispatch_to(focused, event) end
  elseif event.type == "focus" then
    self.focused = event.focused
    if self.on_focus then self.on_focus(event.focused) end
  end

  -- Safety net: keep the previous "repaint after every event" guarantee for
  -- widgets that mutate state without invalidating.
  if (event.type == "key" or event.type == "paste")
     and not self.full_dirty and #self.dirty_regions == 0 then
    self:invalidate()
  end
end

function App:dispatch_all(events)
  for _, event in ipairs(events) do self:dispatch(event) end
end

-- ---------------------------------------------------------------------------
-- loop
-- ---------------------------------------------------------------------------

function App:loop()
  local last_w, last_h = self.terminal:size()
  local ticks = 0
  -- stty size is a subprocess: checking every tick would idle at several
  -- shells/second. 1 s keeps resize responsive without the idle cost.
  local SIZE_CHECK_TICKS = 10
  while self.running do
    if self.dirty then self:draw() end
    local chunk = self.terminal:read(1)
    if chunk == nil and not self.terminal.timed then
      self.running = false
    elseif chunk == nil or chunk == "" then
      self:dispatch_all(self.parser:flush())
      self.timers:advance(100)
      self.timers:run()
    else
      self:dispatch_all(self.parser:feed(chunk))
      self.timers:run()
    end

    ticks = ticks + 1
    if ticks % SIZE_CHECK_TICKS == 0 then
      local w, h = self.terminal:size()
      if w ~= last_w or h ~= last_h then
        last_w, last_h = w, h
        self:relayout()
        if self.on_resize then self.on_resize(w, h) end
      end
    end
  end
end

function App:cleanup()
  if not self.terminal.plain then
    if self.mouse then
      self.terminal:write(ansi.mouse(false) .. ansi.mouse_sgr(false))
    end
    if self.caps then
      if self.caps.focus_events then self.terminal:write(ansi.focus_events(false)) end
      if self.caps.kitty_keyboard then self.terminal:write(ansi.kitty_keyboard(false)) end
    end
    self.terminal:write(ansi.bracketed_paste(false) .. ansi.autowrap(true) .. ansi.show_cursor())
  end
  self.terminal:alt_screen(false)
  self.terminal:raw(false)
  self.terminal:flush()
  self.terminal:close()
  if self.terminal.plain and self.last_plain then
    self.terminal:write_plain(self.last_plain)
  end
end

function App:run()
  if not self.root then error("termlib.app: set a root widget before run()") end
  self.terminal:raw(true)
  self.terminal:alt_screen(true)
  if not self.terminal.plain then
    self.terminal:write(ansi.hide_cursor() .. ansi.bracketed_paste(true) .. ansi.autowrap(false))
    if self.caps then
      if self.caps.focus_events then self.terminal:write(ansi.focus_events(true)) end
      if self.caps.kitty_keyboard then self.terminal:write(ansi.kitty_keyboard(true)) end
    end
    if self.mouse then
      self.terminal:write(ansi.mouse(true) .. ansi.mouse_sgr(true))
    end
    self.terminal:flush()
  end
  self.running = true
  local ok, err = pcall(function() self:loop() end)
  self.running = false
  self:cleanup()
  self.root:detach()
  self:close_all_layers()
  if not ok then error(err) end
  if self.on_quit then self.on_quit() end
end

return App
