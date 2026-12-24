-- LOVE Native joystick fixture: the engine attaches SDL's virtual joystick
-- when LOVE_NATIVE_VIRTUAL_JOYSTICK is set, because the CI machine has no
-- gamepad.  What is proven here is the device event path: love.joystickadded
-- fires, the device is listed with its SDL name and opens as a Joystick.
-- It is a virtual device, not physical hardware, and the runner says so.
local LOG = "run.log"
local FRAMES = 5
local state = { frames = 0, added = 0, count = 0, name = "none", gamepad = false }

function love.joystickadded(j)
  state.added = state.added + 1
  if j then state.name = j:getName() end
end

function love.load()
  love.window.setTitle("LOVE Native - joystick")
end

function love.update()
  state.frames = state.frames + 1
  if state.frames < FRAMES then return end
  local js = love.joystick.getJoysticks()
  state.count = #js
  if js[1] then
    state.name = js[1]:getName()
    state.gamepad = js[1]:isGamepad()
  end
  local fields = {
    ("joysticks=%d"):format(state.count),
    ("added=%d"):format(state.added),
    ("name=%s"):format(state.name:gsub(" ", "_")),
    ("gamepad=%s"):format(tostring(state.gamepad)),
  }
  love.filesystem.write(LOG, table.concat(fields, " ") .. "\n")
  print(table.concat(fields, " "))
  love.event.quit()
end

function love.draw()
  love.graphics.print("joystick fixture", 20, 20)
end

function love.keypressed(key)
  if key == "escape" then love.event.quit() end
end
