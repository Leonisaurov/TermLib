-- TermLib: event types and a small timer wheel.
-- Timers use a monotonic millisecond counter advanced by the application loop,
-- so no platform-specific clock is needed (works on 5.1 through 5.5).

local M = {}

--- Create a plain event table: event.new{ type = "key", key = "a" }.
function M.new(t)
  t = t or {}
  t.type = t.type or "event"
  return t
end

local Timers = {}
Timers.__index = Timers
M.Timers = Timers

function M.timers()
  return setmetatable({ now = 0, heap = {}, next_id = 1 }, Timers)
end

function Timers:_add(ms, fn, repeating)
  local id = self.next_id
  self.next_id = id + 1
  self.heap[#self.heap + 1] = {
    id = id,
    due = self.now + math.max(0, ms or 0),
    fn = fn,
    interval = repeating and math.max(1, ms or 1) or nil,
  }
  return id
end

--- Run fn once after ms milliseconds.
function Timers:after(ms, fn) return self:_add(ms, fn, false) end

--- Run fn every ms milliseconds until cancelled.
function Timers:every(ms, fn) return self:_add(ms, fn, true) end

function Timers:cancel(id)
  for i = #self.heap, 1, -1 do
    if self.heap[i].id == id then table.remove(self.heap, i) end
  end
end

--- True while a timer with this id is pending (not fired once, not cancelled).
function Timers:is_active(id)
  for _, timer in ipairs(self.heap) do
    if timer.id == id then return true end
  end
  return false
end

function Timers:clear()
  self.heap = {}
end

--- Advance the timer clock.
function Timers:advance(ms)
  self.now = self.now + (ms or 0)
end

--- Milliseconds until the next timer, capped at cap (default 100).
function Timers:next_delay(cap)
  cap = cap or 100
  local best
  for _, t in ipairs(self.heap) do
    local d = t.due - self.now
    if not best or d < best then best = d end
  end
  if not best then return cap end
  if best < 0 then best = 0 end
  if best > cap then best = cap end
  return best
end

--- Fire every timer that is due.
function Timers:run()
  local due
  for i = #self.heap, 1, -1 do
    local t = self.heap[i]
    if t.due <= self.now then
      table.remove(self.heap, i)
      due = due or {}
      due[#due + 1] = t
      if t.interval then
        t.due = self.now + t.interval
        self.heap[#self.heap + 1] = t
      end
    end
  end
  if not due then return end
  if #due > 1 then
    table.sort(due, function(a, b) return a.due < b.due end)
  end
  for _, t in ipairs(due) do t.fn() end
end

return M
