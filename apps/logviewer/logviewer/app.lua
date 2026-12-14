-- Log Viewer: explore large logs and follow files in real time, built only on
-- the public TermLib API.
--
--   lua main.lua [file.log]
--
-- Keys: Ctrl-O open · Ctrl-F filter · Ctrl-S search · Ctrl-N/P next/prev match
--       Ctrl-T follow · Ctrl-B bookmark · F6 next bookmark · Ctrl-J JSON
--       Ctrl-K level filter · Ctrl-E export · F5 reload · Ctrl-Q quit

local tui = require("termlib")
local logmod = require("logviewer.logfile")
local scannermod = require("logviewer.scanner")

-- Untrusted text (paths, log lines, error messages) is made visible before
-- it reaches a widget: a log entry must never emit terminal control sequences.
local sanitize = tui.unicode.sanitize

local M = {}

local App = {}
App.__index = App
M.App = App

local LEVEL_FILTERS = { "all", "info", "warn", "error" }
local LEVEL_MIN = { all = 0, info = 3, warn = 4, error = 5 }
local TICK_MS = 100
local INDEX_BUDGET = 262144    -- bytes indexed per tick
local SCAN_BUDGET = 2000       -- lines scanned per tick
local EXPORT_BUDGET = 2000     -- lines written per tick

-- ---------------------------------------------------------------------------
-- construction
-- ---------------------------------------------------------------------------

--- Create the viewer. opts.app and opts.file can be injected (tests, scripts);
-- opts.follow (default true), opts.json, opts.page-independent.
function M.new(opts)
  opts = opts or {}
  local self = setmetatable({}, App)
  self.app = opts.app or tui.app{ mouse = true }
  self.follow = opts.follow ~= false
  self.json = opts.json or false
  self.format_json = opts.format_json or false
  self.level_filter = "all"
  self.filter_text = ""
  self.search_text = ""
  self.bookmarks = {}
  self.messages = {}
  self.max_messages = opts.max_messages or 200
  self.logfile = nil
  self.scanner = nil
  self.export = nil
  self:_build_ui()
  self:_bind_commands()
  self.timer = self.app:every(TICK_MS, function() self:tick() end)
  if opts.file then self:open(opts.file) end
  return self
end

function App:_build_ui()
  self.header_title = tui.label{ text = " Log Viewer ", style = "bold cyan" }
  self.file_label = tui.label{ text = "(no file)", flex = 1 }
  self.mode_label = tui.label{ text = "", style = "bold yellow" }
  self.header = tui.box{ direction = "row", height = 1 }
  self.header:add(self.header_title)
  self.header:add(self.file_label)
  self.header:add(self.mode_label)

  self.filter_input = tui.input{ placeholder = "filter (Ctrl-F)" }
  self.filter_input.on_submit = function() self:apply_filter() end
  self.search_input = tui.input{ placeholder = "search (Ctrl-S)" }
  self.search_input.on_change = function(value) self.search_text = value or "" end
  self.search_input.on_submit = function() self:find_next(1) end
  self.level_label = tui.label{ text = "level: all", width = 12, text_align = "right" }
  self.toolbar = tui.box{ direction = "row", height = 1, gap = 1 }
  self.toolbar:add(tui.label{ text = " Filter: " })
  self.toolbar:add(self.filter_input)
  self.toolbar:add(tui.label{ text = " Search: " })
  self.toolbar:add(self.search_input)
  self.toolbar:add(self.level_label)

  self.log_list = tui.virtuallist{
    source = { count = function() return 0 end, line = function() return "" end },
    empty_text = "open a log file (Ctrl-O)",
    marker = "▸ ",
  }

  self.messages_list = tui.list{ items = {}, empty_text = "no messages" }

  self.dock = tui.dock{
    bottom = 5,
    flex = 1,
    panels = {
      { id = "main", title = "Log", area = "center", widget = self.log_list },
      { id = "messages", title = "Messages", area = "bottom", widget = self.messages_list },
    },
  }

  self.notifications = tui.notifications{ max_items = 2, timeout = 4000 }
  self.stats_label = tui.label{ text = "ready" }
  self.status = tui.label{ text = "open a log file (Ctrl-O)" }
  self.mode_label:set_text(self.follow and "▶ follow" or "‖ paused")

  self.root = tui.box{ direction = "column" }
  self.root:add(self.header)
  self.root:add(self.toolbar)
  self.root:add(self.dock)
  self.root:add(self.notifications)
  self.root:add(self.stats_label)
  self.root:add(self.status)
  self.app:set_root(self.root)
  self.app:focus_widget(self.log_list)
end

function App:_bind_commands()
  local commands = tui.commands.new()
  local function bind(name, keys, description, run)
    commands:register(name, { keys = keys, description = description, run = run })
  end
  bind("open", { "ctrl+o" }, "Open a log file", function() self:open_dialog() end)
  bind("quit", { "ctrl+q" }, "Quit", function() self.app:quit() end)
  bind("filter", { "ctrl+f" }, "Focus the filter", function()
    self.app:focus_widget(self.filter_input)
  end)
  bind("search", { "ctrl+s" }, "Focus the search", function()
    self.app:focus_widget(self.search_input)
  end)
  bind("next", { "ctrl+n" }, "Next search match", function() self:find_next(1) end)
  bind("prev", { "ctrl+p" }, "Previous search match", function() self:find_next(-1) end)
  bind("follow", { "ctrl+t" }, "Pause or resume following", function() self:toggle_follow() end)
  bind("bookmark", { "ctrl+b" }, "Toggle a bookmark", function() self:toggle_bookmark() end)
  bind("next_bookmark", { "f6" }, "Next bookmark", function() self:next_bookmark() end)
  bind("json", { "ctrl+j" }, "Cycle JSON Lines parsing", function() self:cycle_json() end)
  bind("level", { "ctrl+k" }, "Cycle the level filter", function() self:cycle_level() end)
  bind("export", { "ctrl+e" }, "Export the filtered view", function() self:export_dialog() end)
  bind("reload", { "f5" }, "Reload and resume", function()
    self.follow = true
    self:apply_filter()
    self:notify("reloaded", "info")
  end)
  self.commands = commands
  self.app:set_commands(commands)
end

-- ---------------------------------------------------------------------------
-- messages
-- ---------------------------------------------------------------------------

function App:log(text, level)
  level = level or "info"
  text = sanitize(text)
  local symbol = level == "error" and "✗" or level == "warning" and "!" or level == "success" and "✓" or "·"
  table.insert(self.messages, 1, symbol .. " " .. tostring(text))
  while #self.messages > self.max_messages do table.remove(self.messages) end
  self.messages_list:set_items(self.messages)
  if self.notifications then self.notifications:notify(text, level) end
end

function App:notify(text, level)
  self:log(text, level)
end

function App:error(text)
  self:log(text, "error")
  self.status:set_text("✗ " .. sanitize(text))
end

-- ---------------------------------------------------------------------------
-- file lifecycle
-- ---------------------------------------------------------------------------

--- Open a file and index its first chunk (the rest continues in tick()).
function App:open(path)
  if not path or path == "" then return end
  self:cancel_export("cancelled: another file was opened")
  if self.logfile then self.logfile:close() end
  local logfile, err = logmod.open(path)
  if not logfile then
    self:error(err or ("cannot open " .. path))
    return
  end
  self.logfile = logfile
  self.path = path
  self.file_label:set_text(" " .. sanitize(path) .. " ")
  self.bookmarks = {}
  self.scanner = nil
  self.filter_text = ""
  self.filter_input:set_value("")
  self.log_list:set_source(self:view_source())
  self.log_list.selected = 1
  self.log_list.offset = 1
  self:index_step(INDEX_BUDGET)
  self:refresh_labels()
  self.status:set_text("opened " .. sanitize(path))
  self:notify("opened " .. path, "success")
end

function App:open_dialog()
  local picker = tui.filepicker{
    title = "Open log",
    start = ".",
    on_select = function(path) self:open(path) end,
  }
  picker:open(self.app)
end

--- Read at most budget bytes, detecting rotation/truncation.
function App:index_step(budget)
  if not self.logfile then return 0 end
  local read, state = self.logfile:refresh(budget, true)
  if state == "rotated" or state == "truncated" then self:on_file_reset(state) end
  return read
end

function App:on_file_reset(state)
  if self._resetting then return end
  self._resetting = true
  self.bookmarks = {}
  self:cancel_export("cancelled: the file " .. (state or "changed"))
  if self.scanner then self.scanner:reset() end
  self.log_list:set_source(self:view_source())
  self.log_list.selected = 1
  -- A reset is an event, not routine following: index one bounded chunk so
  -- the view shows the new file immediately even while paused.
  local ok, err = pcall(self.index_step, self, INDEX_BUDGET)
  self._resetting = false
  if not ok then self:error(err) end
  self:notify("file " .. (state or "changed") .. "; reloaded from the start", "warning")
end

--- One bounded unit of work: index/follow, scan the filter, export.
function App:tick()
  if not self.logfile then return end
  local at_end = self:at_end()
  -- Paused still detects rotation/truncation (budget 0 reads nothing), so a
  -- replaced file never leaves the view pointing at stale line numbers.
  local read, state = self.logfile:refresh(self.follow and INDEX_BUDGET or 0, true)
  if state == "rotated" or state == "truncated" then
    self:on_file_reset(state)
    self:refresh_labels()
  elseif read > 0 then
    if at_end and self.follow then self.log_list:select(self:view_count()) end
    self:refresh_labels()
  end
  if self.scanner and not self.scanner:done() then
    self.scanner:step(SCAN_BUDGET)
    if self.scanner:done() then self:on_scan_done() end
    self.log_list:invalidate()
  end
  self:export_step(EXPORT_BUDGET)
end

function App:on_scan_done()
  self:refresh_labels()
  self.status:set_text(string.format("filter complete: %d matches", self.scanner:count()))
  self.log_list:invalidate()
end

--- True when the selection is at the last visible row.
function App:at_end()
  return self.log_list.selected >= self:view_count()
end

function App:refresh_labels()
  if not self.logfile then return end
  local indexed, size = self.logfile:indexed()
  local percent = size > 0 and math.floor(indexed * 100 / size) or 100
  local levels = {}
  for _, name in ipairs(logmod.LEVEL_NAMES) do
    local n = self.logfile.levels[name]
    if n and n > 0 then levels[#levels + 1] = name:upper():sub(1, 1) .. ":" .. n end
  end
  local matches = ""
  if self.scanner then
    matches = " · matches " .. self.scanner:count() .. (self.scanner:truncated() and "+" or "")
      .. string.format(" (%d%%)", math.floor(self.scanner:progress() * 100))
  end
  self.stats_label:set_text(string.format("%d lines · %d KB · indexed %d%%%s%s · %s",
    self.logfile:line_count(), math.floor(size / 1024), percent, matches,
    #levels > 0 and (" · " .. table.concat(levels, " ")) or "",
    self.follow and "following" or "paused"))
end

function App:toggle_follow()
  self.follow = not self.follow
  self.mode_label:set_text(self.follow and "▶ follow" or "‖ paused")
  self:notify(self.follow and "following the file" or "paused", "info")
  self:refresh_labels()
end

-- ---------------------------------------------------------------------------
-- filtering and searching
-- ---------------------------------------------------------------------------

function App:matches_filter(text)
  if self.level_filter ~= "all" then
    local level = logmod.line_level(text, self.json)
    if (logmod.LEVELS[level] or 0) < LEVEL_MIN[self.level_filter] then return false end
  end
  if self.filter_text ~= "" and not text:lower():find(self.filter_text:lower(), 1, true) then
    return false
  end
  return true
end

--- Rebuild the scanner for the current filter and level settings.
function App:rebuild_scanner()
  if not self.logfile then return end
  if self.filter_text == "" and self.level_filter == "all" then
    self.scanner = nil
  else
    self.scanner = scannermod.new(self.logfile, {
      predicate = function(text) return self:matches_filter(text) end,
    })
  end
  self.log_list:set_source(self:view_source())
  self.log_list.selected = 1
  self.log_list.offset = 1
  self:refresh_labels()
end

function App:apply_filter()
  self.filter_text = self.filter_input:get_value() or ""
  self:rebuild_scanner()
end

function App:cycle_level()
  local index = 1
  for i, name in ipairs(LEVEL_FILTERS) do if name == self.level_filter then index = i end end
  self.level_filter = LEVEL_FILTERS[index % #LEVEL_FILTERS + 1]
  self.level_label:set_text("level: " .. self.level_filter)
  self:rebuild_scanner()
end

--- raw -> parsed JSON Lines -> compact rendering -> raw
function App:cycle_json()
  if not self.json then
    self.json = true
    self.format_json = false
  elseif not self.format_json then
    self.format_json = true
  else
    self.json, self.format_json = false, false
  end
  self.mode_label:set_text(self.json and (self.format_json and "json compact" or "json") or "")
  self:rebuild_scanner()
end

function App:view_count()
  if self.scanner then return self.scanner:count() end
  return self.logfile and self.logfile:line_count() or 0
end

--- File line number of a view index.
function App:file_line(index)
  if self.scanner then return self.scanner:get(index) end
  return index
end

local function highlight_segments(text, query)
  if not query or query == "" then return nil end
  local segments = {}
  local lower, needle = text:lower(), query:lower()
  local position = 1
  while true do
    local start = lower:find(needle, position, true)
    if not start then break end
    if start > position then segments[#segments + 1] = { text = text:sub(position, start - 1) } end
    segments[#segments + 1] = {
      text = text:sub(start, start + #needle - 1),
      style = tui.theme.get("search_match"),
    }
    position = start + #needle
  end
  if #segments == 0 then return nil end
  if position <= #text then segments[#segments + 1] = { text = text:sub(position) } end
  return segments
end

function App:view_source()
  return {
    count = function() return self:view_count() end,
    line = function(index)
      local line_no = self:file_line(index)
      local text = self.logfile and self.logfile:line(line_no) or ""
      if self.format_json and self.json then text = logmod.format_json(text) end
      local segments = {}
      if self.bookmarks[line_no] then
        segments[#segments + 1] = { text = "★ ", style = tui.theme.get("bookmark") }
      end
      local highlighted = highlight_segments(text, self.search_text)
      if highlighted then
        for _, segment in ipairs(highlighted) do segments[#segments + 1] = segment end
      elseif #segments > 0 then
        segments[#segments + 1] = { text = text }
      else
        return text
      end
      return { text = text, segments = segments }
    end,
    style = function(index)
      local line_no = self:file_line(index)
      local text = self.logfile and self.logfile:line(line_no) or ""
      local level = logmod.line_level(text, self.json)
      return tui.theme.get("log_" .. (level or "info"))
    end,
  }
end

--- Move to the next (direction 1) or previous (-1) search match in the view.
function App:find_next(direction)
  if not self.logfile then
    self:notify("open a log file first", "warning")
    return false
  end
  if self.search_text == "" then
    self:notify("type a search first (Ctrl-S)", "warning")
    return false
  end
  local total = self:view_count()
  if total == 0 then return false end
  local index = self.log_list.selected
  local limit = math.min(total, 200000)
  for _ = 1, limit do
    index = index + (direction or 1)
    if index < 1 then index = total elseif index > total then index = 1 end
    local text = self.logfile:line(self:file_line(index)) or ""
    if text:lower():find(self.search_text:lower(), 1, true) then
      self.log_list:select(index)
      self.status:set_text("match at line " .. self:file_line(index))
      return true
    end
  end
  self:notify("no match in the first " .. limit .. " view lines", "warning")
  return false
end

-- ---------------------------------------------------------------------------
-- bookmarks
-- ---------------------------------------------------------------------------

function App:toggle_bookmark()
  if not self.logfile then return end
  local line_no = self:file_line(self.log_list.selected)
  if self.bookmarks[line_no] then
    self.bookmarks[line_no] = nil
    self:notify("bookmark removed from line " .. line_no, "info")
  else
    self.bookmarks[line_no] = true
    self:notify("bookmarked line " .. line_no, "success")
  end
  self.log_list:invalidate()
end

function App:bookmark_lines()
  local lines = {}
  for line in pairs(self.bookmarks) do lines[#lines + 1] = line end
  table.sort(lines)
  return lines
end

function App:next_bookmark()
  local lines = self:bookmark_lines()
  if #lines == 0 then
    self:notify("no bookmarks", "warning")
    return false
  end
  local current = self:file_line(self.log_list.selected)
  local target = lines[1]
  for _, line in ipairs(lines) do
    if line > current then target = line; break end
  end
  return self:goto_line(target)
end

--- Select the view entry that shows a file line (binary search when filtered).
function App:goto_line(line_no)
  if not self.scanner then
    self.log_list:select(line_no)
    return true
  end
  local matches = self.scanner.matches
  local lo, hi = 1, #matches
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    if matches[mid] == line_no then
      self.log_list:select(mid)
      return true
    elseif matches[mid] < line_no then
      lo = mid + 1
    else
      hi = mid - 1
    end
  end
  self:notify("line " .. line_no .. " is not in the filtered view", "warning")
  return false
end

-- ---------------------------------------------------------------------------
-- export
-- ---------------------------------------------------------------------------

function App:export_dialog()
  if not self.logfile then
    self:error("nothing to export")
    return
  end
  local path = tui.input{ value = "export.log" }
  local form = tui.form{
    fields = { { name = "path", label = "File", widget = path, required = true } },
    on_submit = function(values)
      dialog:close()
      self:start_export(values.path)
    end,
  }
  local dialog = tui.dialog{
    title = " Export the filtered view ",
    width = 60,
    height = 8,
    content = form,
    buttons = {
      { text = "Export", on_click = function() form:submit() end, close = false },
      { text = "Cancel" },
    },
  }
  dialog:open(self.app)
end

--- Start a chunked export (written from tick(), never in one blocking pass).
-- The view (scanner or plain file), the file generation and the line numbers
-- are captured now: changing the filter or rotating the file mid-export
-- cannot mix two different views into one output.
function App:start_export(path)
  local handle = io.open(path, "wb")
  if not handle then
    self:error("cannot write " .. path)
    return
  end
  self:cancel_export("cancelled: replaced by a new export")
  self.export = {
    handle = handle,
    path = path,
    index = 1,
    scanner = self.scanner,
    logfile = self.logfile,
    generation = self.logfile.generation or 0,
    total = self:view_count(),
  }
  self:notify("exporting to " .. path, "info")
end

function App:cancel_export(reason)
  local job = self.export
  if not job then return false end
  self.export = nil
  job.handle:close()
  os.remove(job.path)
  if reason then self:notify(reason, "warning") end
  return true
end

function App:export_step(budget)
  local job = self.export
  if not job then return false end
  if (job.logfile.generation or 0) ~= job.generation then
    self:cancel_export("export cancelled: the file was reset")
    return false
  end
  for _ = 1, budget or EXPORT_BUDGET do
    if job.index > job.total then
      job.handle:close()
      self.export = nil
      self:notify("exported " .. (job.index - 1) .. " lines to " .. job.path, "success")
      return false
    end
    local line_no = job.scanner and job.scanner:get(job.index) or job.index
    job.handle:write(job.logfile:line(line_no) or "", "\n")
    job.index = job.index + 1
  end
  return true
end

-- ---------------------------------------------------------------------------
-- lifecycle
-- ---------------------------------------------------------------------------

function App:dispose()
  if self.timer then
    self.app:cancel(self.timer)
    self.timer = nil
  end
  self:cancel_export(nil)
  if self.logfile then self.logfile:close(); self.logfile = nil end
end

function App:run()
  local ok, err = pcall(function() self.app:run() end)
  self:dispose()
  if not ok then error(err) end
end

return M
