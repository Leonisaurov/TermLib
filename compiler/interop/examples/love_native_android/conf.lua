function love.conf(t)
  t.identity = "termlib_love_android_test"
  t.appendidentity = false
  t.version = "11.5"
  t.console = false
  t.window.title = "TermLib LOVE Android"
  t.window.width = 640
  t.window.height = 480
  t.window.resizable = true
  t.window.highdpi = false
  t.window.vsync = 1
  t.audio.mic = false
  t.audio.mixwithsystem = false
  t.externalstorage = false
end
