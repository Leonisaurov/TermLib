local tree = os.getenv('TREE')
package.path = tree .. '/src/?.lua;' .. tree .. '/src/?/init.lua;' .. package.path
local tui = require('termlib')
local N = tonumber(arg[1] or '2000')
local ticks, size_calls, quit = 0, 0, false
local app
local term = {
  plain = false, timed = true,
  raw = function() end, alt_screen = function() end, flush = function() end,
  write = function() end, write_plain = function() end, close = function() end,
  size = function() size_calls = size_calls + 1; return 80, 24 end,
  read = function()
    if quit then return nil end
    ticks = ticks + 1
    if ticks >= N then quit = true; app:quit() end
    return ''
  end,
}
app = tui.app{ terminal = term, caps = {} }
local box = tui.box{ border = 'rounded', padding = 1 }
box:add(tui.label('idle loop'))
app:set_root(box)
app:after(1000000, function() end)
local t0 = os.clock()
app:run()
local cpu = os.clock() - t0
print(string.format('cpu=%.6f ticks=%d size_calls=%d us_per_tick=%.3f', cpu, ticks, size_calls, cpu / ticks * 1e6))
