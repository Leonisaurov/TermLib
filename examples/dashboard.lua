-- Metrics dashboard: real /proc metrics on Linux, sparklines, a virtualized
-- sample table and periodic updates. Data is read from the system, not faked;
-- when /proc is unavailable the dashboard says so.

local here = (arg and arg[0]) or ""
local root_dir = here:match("^(.*)[/\\]examples[/\\][^/\\]*$")
if root_dir == nil or root_dir == "" then root_dir = "." end
package.path = root_dir .. "/src/?.lua;" .. root_dir .. "/src/?/init.lua;" .. (package.path or "")

local tui = require("termlib")

local function read_first(path, pattern)
  local f = io.open(path, "r")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data:match(pattern)
end

local function meminfo()
  local f = io.open("/proc/meminfo", "r")
  if not f then return nil end
  local total, available
  for line in f:lines() do
    total = total or tonumber(line:match("^MemTotal:%s+(%d+)"))
    available = available or tonumber(line:match("^MemAvailable:%s+(%d+)"))
  end
  f:close()
  if not total or not available then return nil end
  return {
    total_mb = total / 1024,
    used_mb = (total - available) / 1024,
    percent = (total - available) / total,
  }
end

local app = tui.app()
-- The footer advertises Ctrl-Q: bind it (Ctrl-C is the App default).
local commands = tui.commands.new()
app:set_commands(commands)
commands:register("quit", { description = "Quit", keys = { "ctrl+q" },
  run = function() app:quit() end })

local root = tui.box{ direction = "column", padding = 1, gap = 1 }
local header = root:add(tui.box{ direction = "row", gap = 2, height = 1 })
header:add(tui.label{ text = "TermLib metrics", style = "bold cyan" })
header:add(tui.spinner{})
local clock = header:add(tui.label{ text = "" })

local middle = root:add(tui.splitpane{ direction = "row", ratio = 0.5, min_size = 20, height = 8 })

local system_box = middle:add(tui.box{ border = "rounded", title = " System ", padding = 1, gap = 0 })
local load_label = system_box:add(tui.label("load: -"))
local uptime_label = system_box:add(tui.label("uptime: -"))
local mem_label = system_box:add(tui.label("memory: -"))
local mem_bar = system_box:add(tui.progress{ value = 0, show_percent = false })

local chart_box = middle:add(tui.box{ border = "rounded", title = " Memory MB ", padding = 1, gap = 0 })
local chart = chart_box:add(tui.sparkline{ values = {} })
chart_box:add(tui.label{ text = "last 30 samples", style = "bright_black" })

local table_box = root:add(tui.box{ border = "rounded", title = " Samples ", flex = 1 })
local samples = table_box:add(tui.table{
  columns = {
    { title = "time", width = 10 },
    { title = "load", width = 8, align = "right" },
    { title = "used MB", width = 10, align = "right" },
    { title = "used %", width = 8, align = "right" },
  },
  rows = {},
  flex = 1,
})

local footer = root:add(tui.label{
  text = "Ctrl-Q quits · real data from /proc when available",
  style = "bright_black",
})

local samples_data = {}

local function update()
  local load = read_first("/proc/loadavg", "^(%S+)")
  local uptime = tonumber(read_first("/proc/uptime", "^(%d+)") or "")
  local mem = meminfo()
  local stamp = os.date("%H:%M:%S")

  clock.text = stamp
  load_label.text = "load: " .. (load or "n/a")
  uptime_label.text = "uptime: " .. (uptime and string.format("%d min", math.floor(uptime / 60)) or "n/a")
  if mem then
    mem_label.text = string.format("memory: %.0f / %.0f MB", mem.used_mb, mem.total_mb)
    mem_bar:set(mem.percent)
    chart:push(math.floor(mem.used_mb))
    if #chart.values > 30 then table.remove(chart.values, 1) end
  else
    mem_label.text = "memory: /proc unavailable"
  end

  samples_data[#samples_data + 1] = {
    stamp,
    load or "-",
    mem and string.format("%.0f", mem.used_mb) or "-",
    mem and string.format("%.0f", mem.percent * 100) or "-",
  }
  if #samples_data > 200 then table.remove(samples_data, 1) end
  samples:set_rows(samples_data)
  samples.selected = #samples_data

  for _, widget in ipairs({ clock, load_label, uptime_label, mem_label }) do
    widget:invalidate()
  end
end

update()
app:every(500, update)
app:set_root(root)
app:run()
