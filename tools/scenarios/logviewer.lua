-- Capture scenario: Log Viewer over a generated log (real app code, real
-- renderer; the headless terminal records every draw()).
local tui = require("termlib")
local viewer_mod = require("logviewer.app")

local path = os.tmpname()
local file = assert(io.open(path, "wb"))
local levels = { "INFO", "DEBUG", "WARN", "ERROR", "TRACE" }
for i = 1, 400 do
  local level = levels[(i % 5) + 1]
  local detail = (i % 9 == 0) and " timeout after 30s" or ""
  file:write(string.format("%s worker %d handled job in %dms path=/api/v%d%s\n",
    level, i, (i * 7) % 900 + 10, i % 11, detail))
end
file:close()

local app = tui.app()
local viewer = viewer_mod.new{ app = app, file = path }

local function settle(rounds)
  for _ = 1, rounds or 200 do viewer:tick() end
  app:relayout()
  app:draw()
end

settle()                          -- indexed, following
viewer.filter_input:set_value("ERROR")
viewer:apply_filter()
settle()                          -- combinable text filter
viewer.search_text = "timeout"
settle()                          -- highlighted search matches
viewer.log_list:select(3)
viewer:toggle_bookmark()
settle()                          -- bookmark marker

viewer:dispose()
os.remove(path)
