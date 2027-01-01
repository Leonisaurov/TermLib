-- One strict-AOT app using both the Raylib bridge and a linked native module.
local z = require("zchecksum")
assert(type(z) == "table")
assert(z.crc32("123456789") == 0xcbf43926)
local ok, err = pcall(z.crc32, {})
assert(not ok and err:match("expects a string"))
collectgarbage("collect")
assert(z.crc32("a\0b") == 0x15e87871)
print("RAYLIB_NATIVE_MODULE=ok crc=cbf43926 binary=15e87871 protected_error=true full_gc=true")
local accent = z.crc32("LuaNC Raylib") % 200 + 40
print("RAYLIB_MODULE_RENDER=accent:" .. accent)

local r = assert(raylib)
local prompt = require("raylib_window_helper")
assert(r.open_window(320, 200, "LuaNC Raylib Bridge"))
assert(r.is_window_ready())
r.set_target_fps(60)
io.stdout:write("RAYLIB_WINDOW_READY=1\n")
io.stdout:flush()

local frames, pressed, down_seen = 0, false, false
while frames < 240 and not r.window_should_close() and not pressed do
  r.begin_drawing()
  r.clear_background(20, 24, 32, 255)
  r.draw_text(prompt, 24, 32, 24, 240, 240, 255, 255)
  r.draw_rectangle(24 + (frames % 200), 100, 24, 24, 80, 190, 255, 255)
  r.draw_circle(120, 150, 16, accent, 180, 60, 255)
  r.draw_line(24, 180, 280, 180, 100, 220, 120, 255)
  r.end_drawing()
  frames = frames + 1
  down_seen = down_seen or r.key_down(r.KEY_SPACE)
  pressed = r.key_pressed(r.KEY_SPACE)
end
r.close_window()
assert(frames > 0, "no frame was submitted")
assert(pressed, "SPACE input was not delivered")
assert(down_seen, "SPACE held state was not observed")
print("RAYLIB_FRAME_INPUT=ok frames=" .. frames .. " key_down=true")
