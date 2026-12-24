-- Representative TermLib application workloads (beyond single-widget micro).
-- Run: lua benchmarks/app_workloads.lua [--repeat N]
--
-- Each workload exercises the public API the way real apps do: input bursts,
-- styled/virtualized lists, Unicode screen painting, an editor over a large
-- document, and a full headless application with a realistic widget tree.

local root = (arg and arg[0] or ""):match("^(.*)[/\\]benchmarks[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local tui = require("termlib")

local function bench(name, iterations, fn)
  fn()
  collectgarbage("collect")
  local t0 = os.clock()
  for _ = 1, iterations do fn() end
  local elapsed = os.clock() - t0
  print(string.format("%-34s %10d %14.2f", name, iterations, elapsed / iterations * 1e6))
end

-- 1. Input bursts: plain text chunk (unbracketed paste/typing), bracketed
-- paste, and mixed key/mouse sequences.
local plain_chunk = string.rep("the quick brown fox jumps over 13 lazy dogs. ", 72)
local paste = "\27[200~" .. string.rep("pasted line of text\n", 300) .. "\27[201~"
local mixed = string.rep("\27[A\27[1;5C\27[<0;12;7M\27[<0;12;7mabc\r\127", 120)
bench("input plain 3KB chunk", 20, function()
  local parser = tui.keys.Parser.new()
  local events = parser:feed(plain_chunk)
  events[#events + 1] = events[#events]
end)
bench("input bracketed paste 5KB", 200, function()
  local parser = tui.keys.Parser.new()
  parser:feed(paste)
end)
bench("input mixed 5KB", 100, function()
  local parser = tui.keys.Parser.new()
  parser:feed(mixed)
end)

-- 2. Screen painting: ASCII and Unicode full frames at a typical size.
local ascii = tui.screen.new(120, 40)
for y = 1, 40 do ascii:print(1, y, string.rep("row " .. y .. " status ok ", 6), y % 2 == 0 and "dim" or "") end
bench("screen render ASCII 120x40", 500, function() ascii:render(nil) end)

local uni = tui.screen.new(80, 24)
for y = 1, 24 do
  uni:print(1, y, string.rep("日志 línea 日本 👨‍👩‍👧 e\u{0301} ", 4), "bold")
end
bench("screen render WIDE/UNICODE 80x24", 300, function() uni:render(nil) end)

local fill_screen = tui.screen.new(120, 40)
bench("screen fill+box 120x40", 500, function()
  fill_screen:fill(1, 1, 120, 40, " ", "")
  fill_screen:box(1, 1, 120, 40, { border = "single", title = "Benchmark" })
end)

-- 3. Large-list virtualization: List (array) and VirtualList (source with
-- styled segments) over 200k / 1M rows.
local big_items = {}
for i = 1, 200000 do big_items[i] = "entry " .. i .. " — línea 日本" end
local list = tui.list{ items = big_items, selected = 100000 }
list:layout{ x = 1, y = 1, w = 70, h = 24 }
local list_screen = tui.screen.new(70, 24)
bench("list draw 200k unicode rows", 500, function()
  list.selected = list.selected == 100000 and 100001 or 100000
  list:draw(list_screen)
end)

local source = {
  count = function() return 1000000 end,
  line = function(i)
    if i % 7 == 0 then
      return { segments = {
        { text = "ERROR ", style = "bold red" },
        { text = "request " .. i .. " path=/api/v1/items cost=12ms ", style = "" },
        { text = "日本", style = "cyan" },
      } }
    end
    return "INFO line " .. i .. " worker=" .. (i % 32) .. " job=" .. i
  end,
}
local vlist = tui.virtuallist{ source = source, selected = 500000 }
vlist:layout{ x = 1, y = 1, w = 100, h = 30 }
local vlist_screen = tui.screen.new(100, 30)
bench("virtuallist 1M styled rows", 500, function()
  vlist.selected = vlist.selected == 500000 and 500001 or 500000
  vlist:draw(vlist_screen)
end)

local table_rows = {}
for i = 1, 100000 do
  table_rows[i] = { id = i, name = "item " .. i, state = i % 2 == 0 and "ok" or "idle", value = i * 1.5 }
end
local tbl = tui.table{
  columns = {
    { title = "ID", key = "id", width = 8 },
    { title = "Name", key = "name", width = 24 },
    { title = "State", key = "state", width = 10 },
    { title = "Value", key = "value", width = 12, align = "right" },
  },
  rows = table_rows, selected = 50000,
}
tbl:layout{ x = 1, y = 1, w = 70, h = 24 }
local table_screen = tui.screen.new(70, 24)
bench("table draw 100k rows", 300, function()
  tbl.selected = tbl.selected == 50000 and 50001 or 50000
  tbl:draw(table_screen)
end)

-- 4. Editor over a large indexed document (5k lines, Lua highlighting).
local lines = {}
for i = 1, 5000 do
  lines[i] = string.format("local value_%04d = { id = %d, name = \"item %d\", ok = true }", i, i, i)
end
local editor = tui.editor{ text = table.concat(lines, "\n"), show_numbers = true }
editor:layout{ x = 1, y = 1, w = 100, h = 30 }
local editor_screen = tui.screen.new(100, 30)
bench("editor draw 5k lines", 200, function()
  editor:draw(editor_screen)
end)
bench("editor scroll page 5k lines", 100, function()
  editor:goto_line(2500, 1)
  editor:draw(editor_screen)
end)
bench("editor insert 100 chars", 5, function()
  editor:goto_line(2500, 1)
  for _ = 1, 100 do editor:insert("a") end
  for _ = 1, 100 do editor:undo() end
end)

-- 5. Unicode sanitization/fitting of hostile/long text (log viewer rows).
local dirty = string.rep("2026-01-01 INFO request path=/api/v1/items\tstatus=200\r\n", 20)
local clean = string.rep("2026-01-01 INFO request path=/api/v1/items status=200 ", 20)
bench("unicode sanitize ASCII 1.3KB", 3000, function()
  tui.unicode.sanitize(clean)
end)
bench("unicode sanitize control 1.4KB", 1000, function()
  tui.unicode.sanitize(dirty)
end)
bench("unicode fit 1.3KB", 2000, function()
  tui.unicode.fit(clean, 120)
end)

-- 6. Full headless application: split panes, tabs, a 500-row list, a 2k-line
-- editor and 1k-line output, driven by a script of typed characters and
-- navigation keys.
local app_text = {}
for i = 1, 2000 do app_text[i] = "local n" .. i .. " = " .. i end
local app_list_items = {}
for i = 1, 500 do app_list_items[i] = "file_" .. i .. ".lua" end
local app_out = {}
for i = 1, 1000 do app_out[i] = "line " .. i .. " build output" end
local frame_script = {}
for i = 1, 60 do frame_script[i] = "text:a" end
for i = 1, 60 do frame_script[i + 60] = "down" end
bench("app realistic 120 frames", 1, function()
  local terminal = tui.terminal.new{
    backend = "headless", script = frame_script, width = 100, height = 30,
  }
  local app = tui.app{ terminal = terminal }
  local rootbox = tui.box{ direction = "column" }
  local split = tui.splitpane{ direction = "row", ratio = 0.25, flex = 1 }
  local left = tui.box{ border = "rounded", title = " Files " }
  left:add(tui.list{ items = app_list_items, selected = 250, flex = 1 })
  local right = tui.splitpane{ direction = "column", ratio = 0.65, flex = 1 }
  local tabs = tui.tabs{ flex = 1 }
  local ed = tui.editor{ text = table.concat(app_text, "\n"), show_numbers = true }
  local out = tui.textarea{ readonly = true, value = table.concat(app_out, "\n"), flex = 1 }
  tabs:add_tab("app.lua", ed)
  right:add(tabs)
  right:add(tui.box{ border = "rounded", title = " Output " }):add(out)
  split:add(left); split:add(right)
  rootbox:add(split)
  rootbox:add(tui.label(" 100:30  ·  ready  ·  TermLib workload "))
  app:set_root(rootbox)
  app:run()
end)

local f = io.open("/proc/self/status", "r")
if f then
  for line in f:lines() do
    local kb = line:match("^VmHWM:%s+(%d+)")
    if kb then print(string.format("peak memory: %.1f MB", tonumber(kb) / 1024)) end
  end
  f:close()
end
