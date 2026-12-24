-- LOVE Native Android fixture manifest (format version 1).
--
-- One project runs both as a conventional LOVE Android game (for the
-- comparison build) and as a LuaNC AOT Native LOVE Android APK.  The target
-- names Android without pinning an ABI: LuaMake builds each ABI separately
-- and stamps the AOT identity with android-arm64 or android-x86_64.
return {
  format = "luanc-love-project",
  version = 1,
  name = "love_native_android",
  entry = "main.lua",
  modules = { "main.lua", "conf.lua", "logic.lua", "coroutine_probe.lua", "android_bench.lua" },
  assets = {
    "assets/blip.wav",
    "assets/music.wav",
    "assets/sheet.png",
    "assets/sprites.png",
  },
  engine = {
    love = "11.5",
    love_commit = "6eb8d546736d5915a8b5af30b2cf33456dfdcb1a",
    snippets = "auto",
  },
  runtime = { mode = "strict" },
  target = { os = "android" },
  optimize = 1,
  android = {
    application_id = "org.termlib.love_android_test",
    name = "TermLib LOVE Android",
    version_code = 1,
    version_name = "1.0",
    min_sdk = 21,
    target_sdk = 34,
    compile_sdk = 34,
    orientation = "fullSensor",
    permissions = {},
  },
}
