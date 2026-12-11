-- TermLib: terminal backends.
--   posix    : real terminal through stty (raw mode, size, timed reads)
--   dumb     : non-tty stdin; reads one key token per line, prints the final
--              frame as plain text (useful for CI and piping)
--   headless : fully scripted backend for tests (no I/O at all)
-- A custom backend can be supplied through opts.backend as a table.

local ansi = require("termlib.ansi")
local input = require("termlib.input")

local M = {}

local Terminal = {}
Terminal.__index = Terminal
M.Terminal = Terminal

local function capture(cmd)
  local p = io.popen(cmd)
  if not p then return nil end
  local out = p:read("*a")
  p:close()
  if not out then return nil end
  return (out:gsub("%s+$", ""))
end

local function exec_ok(cmd)
  local a, _, c = os.execute(cmd)
  if type(a) == "number" then return a == 0 end
  return a == true and (c == nil or c == 0)
end

function Terminal.new(opts)
  opts = opts or {}
  local self = setmetatable({}, Terminal)
  self.input = opts.input or io.stdin
  self.output = opts.output or io.stdout
  self.backend = opts.backend
  self.width = opts.width
  self.height = opts.height
  self.size_fn = opts.size
  self.script = opts.script
  self.script_index = 1
  self.plain_frames = {}
  self.saved_stty = nil
  self.raw_enabled = false
  self._tty = nil
  if not self.backend or self.backend == "auto" then
    if self.script then
      self.backend = "headless"
    elseif self:is_tty() then
      self.backend = "posix"
    else
      self.backend = "dumb"
    end
  end
  self.plain = (self.backend == "dumb" or self.backend == "headless")
  -- In POSIX raw mode a read timeout (min 0 time 1) is reported as nil, which
  -- is indistinguishable from EOF; a real terminal has no EOF in raw mode.
  self.timed = (self.backend == "posix")
  self.mode = "auto"
  return self
end

function Terminal:is_tty()
  if self._tty ~= nil then return self._tty end
  self._tty = exec_ok("test -t 0 && test -t 1")
  return self._tty
end

function Terminal:size()
  if self.size_fn then return self.size_fn() end
  if self.width and self.height then return self.width, self.height end
  if self.backend == "posix" then
    local out = capture("stty size")
    if out then
      local rows, cols = out:match("^(%d+)%s+(%d+)$")
      if rows then
        self.height, self.width = tonumber(rows), tonumber(cols)
        return self.width, self.height
      end
    end
  end
  self.width = tonumber(os.getenv("COLUMNS")) or 80
  self.height = tonumber(os.getenv("LINES")) or 24
  return self.width, self.height
end

--- Enable/disable raw mode. On POSIX this saves and restores stty state.
function Terminal:raw(on)
  if self.backend ~= "posix" then return end
  if on and not self.raw_enabled then
    self.saved_stty = capture("stty -g")
    os.execute("stty raw -echo min 0 time 1")
    self.raw_enabled = true
  elseif not on and self.raw_enabled then
    if self.saved_stty then
      os.execute("stty " .. self.saved_stty)
    else
      os.execute("stty sane")
    end
    self.raw_enabled = false
  end
end

function Terminal:write(s)
  self.output:write(s)
end

function Terminal:flush()
  self.output:flush()
end

--- Read up to n bytes. Returns nil on EOF and "" on read timeout (POSIX raw
-- mode is configured with min 0 time 1, i.e. a 100 ms tick).
function Terminal:read(n)
  n = n or 1
  if self.backend == "headless" then
    local item = self.script and self.script[self.script_index]
    if item == nil then return nil end
    self.script_index = self.script_index + 1
    if type(item) == "function" then item = item() end
    return input.encode(item)
  elseif self.backend == "dumb" then
    local line = self.input:read("*l")
    if line == nil then return nil end
    return input.encode(line)
  else
    return self.input:read(n)
  end
end

function Terminal:alt_screen(on)
  if self.plain then return end
  self:write(on and ansi.alt_screen(true) or ansi.alt_screen(false))
end

--- Emit the final plain-text frame (dumb backend) or store it (headless).
function Terminal:write_plain(text)
  if self.backend == "dumb" then
    self.output:write(text, "\n")
    self.output:flush()
  else
    self.plain_frames[#self.plain_frames + 1] = text
  end
end

function Terminal:close()
  if self.raw_enabled then self:raw(false) end
end

M.new = Terminal.new

return M
