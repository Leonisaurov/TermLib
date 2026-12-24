-- LOVE Native Android functional and lifecycle fixture.
--
-- TERMLIB_ANDROID_NATIVE_SOURCE_MARKER_2026: this comment must never appear
-- in the compiled APK (the audit checks it); the game is native code.
--
-- Runs on Android under conventional LOVE 11.5 (reference comparison) and
-- under LuaNC AOT Native LOVE (the real product).  It exercises:
--   * images, textures, quads, fonts/text, canvas, shader, frame drawing;
--   * touch press/move/release and multiple simultaneous touches;
--   * keyboard events and the Android back button;
--   * streaming music + sound effects;
--   * APK asset reads through love.filesystem;
--   * persistent save data across restarts;
--   * pause/resume (focus/visible), orientation/resize, surface recreation;
--   * native game logic in a separate required module.
-- Every observable state is logged with a TERMLIB_ANDROID prefix (print is
-- routed to logcat on Android), so the emulator harness can assert real
-- behavior rather than only a startup line.

local logic = require("logic")
local coroutine_probe = require("coroutine_probe")
local android_bench = require("android_bench")

local VW, VH = logic.VW, logic.VH
local SAVE_FILE = "termlib_save.txt"

local state = {
  started = false, frames = 0, elapsed = 0, keys = 0,
  score = 0, loaded_score = 0, saves = 0,
  touches = 0, touch_moves = 0, touch_releases = 0,
  active_touches = 0, max_touches = 0,
  blips = 0, music_tell = 0,
  resizes = 0, focus_events = 0, visible_events = 0,
  rotates = 0, clicks = 0, mouse_moves = 0,
  last_focus = true, visible = true,
  last_w = 0, last_h = 0, window_changes = 0,
}

local images, quads, fonts, sounds, canvas, shader
local active = {}
local anim = 0
local flame_quad
local started_at = 0
local next_state_log = 0
local summary_pending = nil
local finished = false
local capture_done = false
local last_quit_button = { x = 0, y = 0 }

local function key_values(extra)
  local parts = {
    string.format("frames=%d", state.frames),
    string.format("elapsed=%.3f", state.elapsed),
    string.format("score=%d", state.score),
    string.format("loaded_score=%d", state.loaded_score),
    string.format("saves=%d", state.saves),
    string.format("keys=%d", state.keys),
    string.format("touches=%d", state.touches),
    string.format("touch_moves=%d", state.touch_moves),
    string.format("touch_releases=%d", state.touch_releases),
    string.format("active_touches=%d", state.active_touches),
    string.format("max_touches=%d", state.max_touches),
    string.format("blips=%d", state.blips),
    string.format("music_tell=%.3f", state.music_tell),
    string.format("resizes=%d", state.resizes),
    string.format("focus_events=%d", state.focus_events),
    string.format("visible_events=%d", state.visible_events),
    string.format("rotates=%d", state.rotates),
    string.format("clicks=%d", state.clicks),
    string.format("window=%dx%d", state.last_w, state.last_h),
    string.format("window_changes=%d", state.window_changes),
    string.format("focus=%s", tostring(state.last_focus)),
    string.format("visible=%s", tostring(state.visible)),
    string.format("quitbtn=%d,%d", last_quit_button.x, last_quit_button.y),
    string.format("gc_kb=%d", math.floor(collectgarbage("count"))),
  }
  if extra and extra ~= "" then parts[#parts + 1] = extra end
  return table.concat(parts, " ")
end

local function log_event(name, extra)
  print("TERMLIB_ANDROID EVENT " .. name .. " " .. key_values(extra or ""))
end

local function log_state(tag)
  print("TERMLIB_ANDROID STATE " .. (tag or "tick") .. " " .. key_values())
end

local function save_now()
  local ok = love.filesystem.write(SAVE_FILE, tostring(state.score))
  if ok then state.saves = state.saves + 1 end
  return ok
end

local function quit_rect()
  local ww, wh = love.graphics.getDimensions()
  local scale, ox, oy = logic.letterbox(ww, wh)
  local vx, vy, vw, vh = VW - 112, 14, 96, 36
  return ox + vx * scale, oy + vy * scale, vw * scale, vh * scale, scale, ox, oy
end

local function finish(reason)
  if finished then return end
  finished = true
  save_now()
  local ww, wh = love.graphics.getDimensions()
  local extra = string.format("reason=%s window=%dx%d", tostring(reason), ww, wh)
  print("TERMLIB_ANDROID FINAL " .. key_values(extra))
  love.filesystem.write("run.log", "TERMLIB_ANDROID FINAL " .. key_values(extra) .. "\n")
  if not capture_done then
    capture_done = true
    love.graphics.captureScreenshot("termlib_frame.png")
  end
  summary_pending = love.timer.getTime() + 0.4
end

local function update_metrics()
  local ww, wh = love.graphics.getDimensions()
  if ww ~= state.last_w or wh ~= state.last_h then
    state.window_changes = state.window_changes + 1
    state.last_w, state.last_h = ww, wh
  end
  if sounds then
    state.music_tell = sounds.music and sounds.music:tell() or 0
  end
  local qx, qy, qw, qh = quit_rect()
  last_quit_button.x = math.floor(qx + qw * 0.5)
  last_quit_button.y = math.floor(qy + qh * 0.5)
end

local function emit_ready()
  local qx, qy = quit_rect()
  local extra = string.format(
    "os=%s identity=%s image=%dx%d sheet_frames=%d canvas=%s shader=%s " ..
    "shader_uniform=%s fonts=%d loaded_score=%d audio_blip=%.2f music=%.2f quit_center=%d,%d",
    love.system.getOS(), love.filesystem.getIdentity(),
    images.ship:getWidth(), images.ship:getHeight(), #quads,
    tostring(canvas ~= nil), tostring(shader ~= nil),
    tostring(shader ~= nil and shader:hasUniform("time") or false),
    #fonts, state.loaded_score,
    sounds.blip:getDuration(), sounds.music:getDuration(),
    math.floor(qx), math.floor(qy))
  print("TERMLIB_ANDROID READY " .. extra)
end

function love.load()
  state.started = true
  started_at = love.timer.getTime()
  state.last_w, state.last_h = love.graphics.getDimensions()
  love.window.setTitle("TermLib LOVE Android")

  -- APK assets through love.filesystem (PhysFS AAsset archiver on Android).
  images = {
    ship = love.graphics.newImage("assets/sprites.png"),
    sheet = love.graphics.newImage("assets/sheet.png"),
  }
  images.ship:setFilter("nearest", "nearest")
  quads = {}
  for i = 0, 3 do
    quads[#quads + 1] = love.graphics.newQuad(i * 16, 0, 16, 16,
      images.sheet:getDimensions())
  end
  flame_quad = quads[1]
  fonts = { love.graphics.newFont(13), love.graphics.newFont(20) }

  -- Canvas + shader: real offscreen rendering and a GPU shader.
  canvas = love.graphics.newCanvas(VW, VH)
  shader = love.graphics.newShader([[
    extern number time;
    vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
      vec4 p = Texel(tex, tc);
      p.rgb *= 0.85 + 0.15 * sin(time * 2.0 + sc.y * 0.05);
      return p * color;
    }
  ]])
  if shader then shader:send("time", 0) end

  -- Streaming music and a sound effect, read from the APK assets.
  sounds = {
    blip = love.audio.newSource("assets/blip.wav", "static"),
    music = love.audio.newSource("assets/music.wav", "stream"),
  }
  sounds.music:setLooping(true)
  sounds.music:setVolume(0.4)
  sounds.music:play()

  -- Persistence from a previous run.
  local bench_active = android_bench.start()
  if bench_active and sounds and sounds.music then
    sounds.music:stop()
  end
  if not bench_active then
    -- Focused coroutine/JNI compatibility fixture: runs before normal play.
    coroutine_probe.run()
    coroutine_probe.start_lifecycle()
  end

  local saved = love.filesystem.read(SAVE_FILE)
  state.loaded_score = tonumber(saved or "") or 0

  update_metrics()
  emit_ready()
  log_state("load")
end

function love.update(dt)
  if android_bench.active then
    android_bench.update(dt)
    return
  end
  coroutine_probe.update_lifecycle()
  state.frames = state.frames + 1
  state.elapsed = state.elapsed + dt
  if state.frames == 30 then
    update_metrics()
    emit_ready()
  end
  anim = anim + dt
  while anim >= 0.12 do
    anim = anim - 0.12
    flame_quad = quads[(state.frames % #quads) + 1]
  end
  if sounds then
    state.music_tell = sounds.music and sounds.music:tell() or 0
  end
  update_metrics()
  if not capture_done and state.frames >= 20 then
    capture_done = true
    love.graphics.captureScreenshot("termlib_frame.png")
  end
  if state.frames >= next_state_log then
    next_state_log = state.frames + 30
    log_state("tick")
  end
  if summary_pending and love.timer.getTime() >= summary_pending then
    summary_pending = nil
    love.event.quit(0)
  end
end

function love.draw()
  if android_bench.active then
    android_bench.draw()
    return
  end
  local ww, wh = love.graphics.getDimensions()
  local scale, ox, oy = logic.letterbox(ww, wh)
  love.graphics.clear(0.02, 0.03, 0.06, 1)
  love.graphics.push()
  love.graphics.translate(ox, oy)
  love.graphics.scale(scale)
  -- LÖVE 11.5 setScissor's C binding uses luaL_checkinteger; LuaJIT
  -- truncates fractional viewport offsets while LuaNC follows Lua 5.4 and
  -- rejects them, so pass rounded integer coordinates explicitly.
  love.graphics.setScissor(math.floor(ox), math.floor(oy),
    math.ceil(VW * scale), math.ceil(VH * scale))

  -- Offscreen canvas drawn through the shader.
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0.02, 0.02, 0.05, 1)
  for i = 1, 60 do
    local x = (i * 97) % VW
    local y = (i * 53) % VH
    local b = 0.25 + 0.4 * ((i % 7) / 7)
    love.graphics.setColor(b, b, 1, 1)
    love.graphics.circle("fill", x, y, 1 + (i % 3) * 0.5)
  end
  love.graphics.setCanvas()
  if shader then
    shader:send("time", love.timer.getTime())
    love.graphics.setShader(shader)
  end
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(canvas)
  love.graphics.setShader()

  -- Sprites and animated quad.
  local px = 80 + math.sin(state.elapsed * 1.7) * 120 + (state.score % 5) * 8
  local py = VH * 0.55 + math.cos(state.elapsed * 1.3) * 50
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(images.ship, px - 16, py - 16)
  love.graphics.draw(images.sheet, flame_quad, px - 8, py + 8)

  -- Active touches drawn as circles.
  for id, pt in pairs(active) do
    love.graphics.setColor(0.3, 0.9, 0.5, 1)
    love.graphics.circle("fill", pt.x, pt.y, 18)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(tostring(id), pt.x + 20, pt.y - 8)
  end

  -- HUD with two fonts.
  love.graphics.setFont(fonts[2])
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.print("TermLib LOVE Android  score " .. state.score, 14, 12)
  love.graphics.setFont(fonts[1])
  love.graphics.print(string.format(
    "frames %d  touches %d  max %d  keys %d  loaded %d",
    state.frames, state.touches, state.max_touches, state.keys, state.loaded_score),
    14, 42)
  love.graphics.print("touch drags / arrows move  -  tap QUIT to exit", 14, 62)

  -- QUIT button (screen-coordinate center is logged for automation).
  local qx, qy, qw, qh = quit_rect()
  local vx = (qx - ox) / scale
  local vy = (qy - oy) / scale
  local vw = qw / scale
  local vh = qh / scale
  love.graphics.setColor(0.75, 0.22, 0.22, 1)
  love.graphics.rectangle("fill", vx, vy, vw, vh, 5, 5)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.printf("QUIT", vx, vy + vh * 0.5 - 9, vw, "center")

  love.graphics.setScissor()
  love.graphics.pop()
end

function love.touchpressed(id, x, y, dx, dy, pressure)
  local vx, vy = logic.touch_to_virtual(x, y)
  active[id] = { x = vx, y = vy }
  state.touches = state.touches + 1
  state.active_touches = 0
  for _ in pairs(active) do state.active_touches = state.active_touches + 1 end
  if state.active_touches > state.max_touches then
    state.max_touches = state.active_touches
  end
  logic.award(state, 1)
  save_now()
  state.blips = state.blips + 1
  sounds.blip:stop(); sounds.blip:play()
  log_event("touchpressed", string.format("id=%s x=%.1f y=%.1f", tostring(id), x, y))

  -- The quit button is hit-tested in virtual (letterboxed) coordinates.
  local qx, qy, qw, qh, scale, ox, oy = quit_rect()
  local sx, sy = ox + vx * scale, oy + vy * scale
  if sx >= qx and sx <= qx + qw and sy >= qy and sy <= qy + qh then
    finish("quit-button")
  end
end

function love.touchmoved(id, x, y, dx, dy, pressure)
  local vx, vy = logic.touch_to_virtual(x, y)
  if active[id] then active[id] = { x = vx, y = vy } end
  state.touch_moves = state.touch_moves + 1
  log_event("touchmoved", string.format("id=%s x=%.1f y=%.1f", tostring(id), x, y))
end

function love.touchreleased(id, x, y, dx, dy, pressure)
  active[id] = nil
  state.touch_releases = state.touch_releases + 1
  state.active_touches = 0
  for _ in pairs(active) do state.active_touches = state.active_touches + 1 end
  log_event("touchreleased", string.format("id=%s k=%d", tostring(id), state.keys))
end

function love.keypressed(key)
  state.keys = state.keys + 1
  logic.award(state, 1)
  save_now()
  log_event("keypressed", "key=" .. tostring(key))
  if key == "escape" then
    finish("escape")
  end
end

function love.mousepressed(x, y, button)
  state.clicks = state.clicks + 1
  log_event("mousepressed", string.format("button=%s", tostring(button)))
end

function love.mousemoved(x, y)
  state.mouse_moves = state.mouse_moves + 1
end

function love.focus(f)
  state.focus_events = state.focus_events + 1
  state.last_focus = f and true or false
  log_event("focus", "value=" .. tostring(f))
end

function love.visible(v)
  state.visible_events = state.visible_events + 1
  state.visible = v and true or false
  log_event("visible", "value=" .. tostring(v))
end

function love.resize(w, h)
  state.resizes = state.resizes + 1
  state.window_changes = state.window_changes + 1
  state.last_w, state.last_h = w, h
  log_event("resize", string.format("w=%d h=%d", w, h))
end

function love.displayrotated(display, orient)
  state.rotates = state.rotates + 1
  log_event("displayrotated", "orient=" .. tostring(orient))
end

function love.lowmemory()
  collectgarbage("collect")
  log_event("lowmemory")
end

function love.quit()
  finish("love.quit")
end
