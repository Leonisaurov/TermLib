-- LOVE Native joystick fixture.  The engine attaches SDL's virtual joystick
-- when LOVE_NATIVE_VIRTUAL_JOYSTICK is set (a test hook: CI has no gamepad).
return {
  format = "luanc-love-project",
  version = 1,
  name = "love_joystick",
  entry = "main.lua",
  modules = { "main.lua" },
  assets = {},
  engine = { love = "11.5", snippets = "auto" },
  runtime = { mode = "strict" },
  optimize = 1,
}
