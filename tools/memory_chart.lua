-- Render a soak CSV (seconds,operations,heap_kb,rss_kb) as a line chart SVG.
--
--   lua tools/memory_chart.lua build/soak-samples.csv docs/captures/soak-memory.svg
--
-- Two series share the time axis and use their own value scale (heap in MB,
-- RSS in MB), each labelled with its maximum. Pure Lua, no dependencies.

local script = arg and arg[0] or ""
local root = script:match("^(.*)[/\\]tools[/\\][^/\\]*$") or "."
if root == "" then root = "." end

local input = arg[1] or (root .. "/build/soak-samples.csv")
local output = arg[2] or (root .. "/docs/captures/soak-memory.svg")

local rows = {}
local f = assert(io.open(input, "r"), "cannot read " .. input)
f:read("*l") -- header
for line in f:lines() do
  local seconds, operations, heap, rss = line:match("^([^,]+),([^,]+),([^,]+),([^,]+)")
  if seconds then
    rows[#rows + 1] = {
      t = tonumber(seconds), ops = tonumber(operations),
      heap = tonumber(heap) / 1024, rss = tonumber(rss) / 1024,
    }
  end
end
f:close()
assert(#rows >= 2, "need at least two samples in " .. input)

local width, height = 720, 320
local left, right, top, bottom = 56, 16, 36, 40
local plot_w = width - left - right
local plot_h = height - top - bottom
local t_max = rows[#rows].t
local function max_of(field)
  local value = 0
  for _, row in ipairs(rows) do value = math.max(value, row[field] or 0) end
  return value
end
local heap_max = math.max(1, max_of("heap"))
local rss_max = math.max(1, max_of("rss"))

local function x(t) return left + (t / t_max) * plot_w end
local function y(value, maximum) return top + plot_h - (value / maximum) * plot_h end

local function polyline(field, maximum, color)
  local points = {}
  for _, row in ipairs(rows) do
    points[#points + 1] = string.format("%.1f,%.1f", x(row.t), y(row[field] or 0, maximum))
  end
  return string.format(
    '<polyline fill="none" stroke="%s" stroke-width="1.6" points="%s"/>',
    color, table.concat(points, " "))
end

local svg = {
  string.format('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">',
    width, height, width, height),
  '<rect width="100%" height="100%" fill="#ffffff"/>',
  string.format('<text x="%d" y="20" font-family="sans-serif" font-size="13" fill="#222">Editor soak: heap and RSS over %.0f s (%d samples)</text>',
    left, t_max, #rows),
  -- axes
  string.format('<line x1="%d" y1="%d" x2="%d" y2="%d" stroke="#888"/>', left, top, left, top + plot_h),
  string.format('<line x1="%d" y1="%d" x2="%d" y2="%d" stroke="#888"/>', left, top + plot_h, left + plot_w, top + plot_h),
  -- gridlines and value labels
  string.format('<text x="4" y="%d" font-family="sans-serif" font-size="10" fill="#444">%.1f MB</text>', top + 4, heap_max),
  string.format('<text x="4" y="%d" font-family="sans-serif" font-size="10" fill="#444">0</text>', top + plot_h),
  string.format('<text x="%d" y="%d" text-anchor="end" font-family="sans-serif" font-size="10" fill="#444">%.0f s</text>', left + plot_w, top + plot_h + 16, t_max),
  string.format('<text x="%d" y="%d" font-family="sans-serif" font-size="10" fill="#444">0 s</text>', left, top + plot_h + 16),
  polyline("rss", rss_max, "#d08a2e"),
  polyline("heap", heap_max, "#2e6fd0"),
  -- legend
  string.format('<text x="%d" y="%d" font-family="sans-serif" font-size="11" fill="#2e6fd0">Lua heap (max %.1f MB)</text>', left, height - 16, heap_max),
  string.format('<text x="%d" y="%d" font-family="sans-serif" font-size="11" fill="#d08a2e">process RSS (max %.1f MB)</text>', left + 220, height - 16, rss_max),
  '</svg>',
}
local out = assert(io.open(output, "w"))
out:write(table.concat(svg, "\n"))
out:close()
print(string.format("wrote %s (%d samples, %.0f s)", output, #rows, t_max))
