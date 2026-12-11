-- Docs tooling: capture every real frame of an app as plain text.
-- It patches the public tui.app constructor to use a headless terminal, runs
-- the real example/studio code and records each frame the renderer produces.
--
--   lua tools/capture.lua hello docs/captures/hello.frames [keys...]
--   lua tools/capture.lua studio docs/captures/studio.frames [keys...]

local script = arg[0] or ""
local root = script:match("^(.*)[/\\]tools[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local tui = require("termlib")

local name = arg[1] or "hello"
local out_path = arg[2] or (root .. "/docs/captures/" .. name .. ".frames")
local keys = {}
for i = 3, #arg do keys[#keys + 1] = arg[i] end
if #keys == 0 then
  if name == "hello" then
    keys = { "enter", "", "tab", "enter" }
  elseif name == "studio" then
    keys = { "f1", "escape", "", "f5", "widget", "enter", "f6", "ctrl+q" }
  end
end

local frames = {}
local original_app = tui.app
tui.app = function(opts)
  opts = opts or {}
  opts.terminal = tui.terminal.new{
    backend = "headless",
    script = keys,
    width = 100,
    height = 30,
  }
  local app = original_app(opts)
  local draw = app.draw
  app.draw = function(self)
    draw(self)
    frames[#frames + 1] = self.last_plain or ""
  end
  return app
end

local target
if name == "hello" then
  target = root .. "/examples/hello.lua"
elseif name == "studio" then
  target = root .. "/studio/main.lua"
else
  error("unknown capture target: " .. name)
end

local ok, err = pcall(dofile, target)
tui.app = original_app
if not ok then error(err) end

local out = {}
for i, frame in ipairs(frames) do
  out[#out + 1] = "--- frame " .. i .. " ---\n" .. frame
end
local f = assert(io.open(out_path, "w"))
f:write(table.concat(out, "\n"))
f:close()
print("captured " .. #frames .. " frames -> " .. out_path)
