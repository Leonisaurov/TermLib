-- End-to-end fixture for the opt-in link-time Raylib bridge.
local r = assert(raylib)
local prompt = require("raylib_window_helper")
assert(r.open_window(320, 200, "LuaNC Raylib Bridge"))
assert(r.is_window_ready())
r.set_target_fps(60)
io.stdout:write("RAYLIB_WINDOW_READY=1\n")
io.stdout:flush()

local frames, pressed = 0, false
while frames < 240 and not r.window_should_close() and not pressed do
  r.begin_drawing()
  r.clear_background(20, 24, 32, 255)
  r.draw_text(prompt, 24, 32, 24, 240, 240, 255, 255)
  assert(not pcall(r.draw_rectangle, 24 + (frames % 200), 100, 0, 24, 255, 80, 40, 255),
    "zero-width rectangle should be rejected")
  r.draw_rectangle(24 + (frames % 200), 100, 24, 24, 80, 190, 255, 255)
  r.end_drawing()
  frames = frames + 1
  pressed = r.key_pressed(r.KEY_SPACE)
end
r.close_window()
assert(frames > 0, "no frame was submitted")
assert(pressed, "SPACE input was not delivered")
print("RAYLIB_FRAME_INPUT=ok frames=" .. frames)
