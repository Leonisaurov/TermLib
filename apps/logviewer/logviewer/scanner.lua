-- Log Viewer: incremental, bounded scan of a LogFile with a predicate.
--
--   local scanner = require("logviewer.scanner").new(logfile, {
--     predicate = function(text, index) return text:find("error", 1, true) end,
--     max_matches = 200000,
--   })
--   while not scanner:done() do scanner:step(2000) end   -- one bounded step
--   scanner:count(), scanner:get(i), scanner:truncated()
--
-- The app calls step() from a timer so a million-line scan never blocks the
-- UI. Memory is bounded by max_matches: past it the view is marked truncated
-- instead of growing without limit. A file reset (rotation/truncation)
-- restarts the scan.

local M = {}

local Scanner = {}
Scanner.__index = Scanner
M.Scanner = Scanner

function M.new(logfile, opts)
  opts = opts or {}
  return setmetatable({
    logfile = logfile,
    predicate = opts.predicate,
    max_matches = opts.max_matches or 200000,
    matches = {},
    cursor = 0,
    truncated_flag = false,
    generation = logfile.generation or 0,
  }, Scanner)
end

function Scanner:reset()
  self.matches = {}
  self.cursor = 0
  self.truncated_flag = false
  self.generation = self.logfile.generation or 0
end

--- Scan at most max_lines lines. Returns lines scanned, done.
function Scanner:step(max_lines)
  if (self.logfile.generation or 0) ~= self.generation then self:reset() end
  local total = self.logfile:line_count()
  local scanned, budget = 0, max_lines or 2000
  while self.cursor < total and scanned < budget do
    self.cursor = self.cursor + 1
    scanned = scanned + 1
    if self.predicate then
      local text = self.logfile:line(self.cursor) or ""
      if self.predicate(text, self.cursor) then
        if #self.matches < self.max_matches then
          self.matches[#self.matches + 1] = self.cursor
        else
          self.truncated_flag = true
        end
      end
    end
  end
  return scanned, self:done()
end

function Scanner:done()
  return self.cursor >= self.logfile:line_count()
end

function Scanner:count()
  return #self.matches
end

--- True when more matches were found than max_matches allowed to keep.
function Scanner:truncated()
  return self.truncated_flag
end

function Scanner:get(index)
  return self.matches[index]
end

function Scanner:progress()
  local total = self.logfile:line_count()
  if total == 0 then return 1 end
  return math.min(1, self.cursor / total)
end

return M
