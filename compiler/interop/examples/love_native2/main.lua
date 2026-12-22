-- LOVE Native L2 fixture: a second, playable original LÖVE game that exercises
-- the engine capabilities L1 did not.
--
-- What it uses, each one observable in the state log:
--   images and textures  assets/sprites.png (the ship)
--   sprites/quads        assets/sheet.png, 4 frames, animated flame
--   fonts and text       two font sizes, measured and drawn
--   canvas               the star field is rendered into a canvas
--   shader               a vignette + scanline effect draws that canvas
--   transforms/camera    world drawing through a translated/scaled camera
--   audio                assets/blip.wav (effects), assets/music.wav (music)
--   physics              love.physics world: dynamic stars, kinematic ship,
--                        static walls, contact callbacks
--   collisions           the ship sensor collects stars on contact
--   keyboard and mouse   arrows move, the mouse aims, a click spawns
--   window resize        the virtual 640x480 screen is letterboxed
--   persistence          the high score survives between runs
--
-- It runs unchanged in conventional LÖVE 11.5 and in LOVE Native: the
-- reference run (LuaJIT) is compared with the LuaNC run by the CI script.
--
-- CI drives it: LOVE_NATIVE_AUTO_FRAMES stops it without input, and xdotool
-- sends the keys, the mouse and the resize.  Escape quits earlier.

local VW, VH = 640, 480
local AUTO_FRAMES = tonumber(os.getenv("LOVE_NATIVE_AUTO_FRAMES") or "") or 0
local HIGHSCORE_FILE = "starfall_highscore.txt"

local state = {
  frames = 0, elapsed = 0, keys = 0, score = 0, spawned = 0, collected = 0,
  contacts = 0, blips = 0, clicks = 0, mouse_moves = 0, resizes = 0,
  resize_last = "none", anim_frames = 0, font_sizes = 0,
  highscore_loaded = 0, saved = false, shader_ok = false, canvas_ok = false,
}

local images, quads, fonts, sounds
local world, ship_body, ship_fixture, walls = nil, nil, nil, {}
local stars, to_destroy = {}, {}
local canvas, shader
local camera = { x = 0, y = 0, shake = 0 }
local anim, flame_quad = 0, nil
local finished, quit_after = false, nil

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- Letterboxing: the virtual screen fits the real window, centred.
local function viewport()
  local ww, wh = love.graphics.getDimensions()
  local scale = math.min(ww / VW, wh / VH)
  return scale, (ww - VW * scale) / 2, (wh - VH * scale) / 2
end

local function finish(reason)
  if finished then return end
  finished = true
  -- Measured evidence, not flags set by the code that created the objects:
  -- the font's text width, the quad's viewport, the shader's uniform and how
  -- many pixels the canvas actually holds.
  local qx, qy, qw, qh = flame_quad:getViewport()
  local canvas_pixels = 0
  do
    local data = canvas:newImageData():getString()
    local i = 1
    while i <= #data do
      if data:byte(i) > 96 then canvas_pixels = canvas_pixels + 1 end
      i = i + 4
    end
  end
  local highscore = math.max(state.score, state.highscore_loaded)
  state.saved = love.filesystem.write(HIGHSCORE_FILE, tostring(highscore)) and true or false
  -- Resource lifecycle: a batch of textures, canvases and shaders created and
  -- released must return the engine's own texture accounting to where it was
  -- (getStats is the engine's, not a flag this fixture sets).
  local texture_before = love.graphics.getStats().texturememory
  do
    local batch = {}
    for i = 1, 12 do
      batch[#batch + 1] = love.graphics.newCanvas(64, 64)
      batch[#batch + 1] = love.graphics.newImage("assets/sprites.png")
    end
    for i = 1, 4 do batch[#batch + 1] = love.graphics.newShader("vec4 effect(vec4 c, Image t, vec2 tc, vec2 sc) { return Texel(t, tc); }") end
    batch = nil
  end
  collectgarbage("collect")
  collectgarbage("collect")
  local resources_released = love.graphics.getStats().texturememory <= texture_before
  local log = table.concat({
    "reason=" .. reason,
    ("frames=%d"):format(state.frames),
    ("elapsed=%.3f"):format(state.elapsed),
    ("score=%d"):format(state.score),
    ("collected=%d"):format(state.collected),
    ("spawned=%d"):format(state.spawned),
    ("contacts=%d"):format(state.contacts),
    ("anim_frames=%d"):format(state.anim_frames),
    ("image=%dx%d"):format(images.ship:getWidth(), images.ship:getHeight()),
    ("sheet_frames=%d"):format(#quads),
    ("quad_viewport=%dx%d"):format(qw, qh),
    ("canvas=" .. tostring(state.canvas_ok)),
    ("canvas_pixels=%d"):format(canvas_pixels),
    ("shader=" .. tostring(state.shader_ok)),
    ("shader_uniform=" .. tostring(shader:hasUniform("time"))),
    ("font_sizes=%d"):format(state.font_sizes),
    ("text_width=%d"):format(fonts.small:getWidth("LOVE Native")),
    ("audio_blips=%d"):format(state.blips),
    ("music=" .. tostring(sounds.music:isPlaying())),
    ("music_tell=%.2f"):format(sounds.music:tell()),
    ("resources_released=" .. tostring(resources_released)),
    ("physics_bodies=%d"):format(world and #world:getBodies() or 0),
    ("keys=%d"):format(state.keys),
    ("mouse_moves=%d"):format(state.mouse_moves),
    ("clicks=%d"):format(state.clicks),
    ("resizes=%d"):format(state.resizes),
    ("resize_last=%s"):format(state.resize_last),
    ("highscore_loaded=%d"):format(state.highscore_loaded),
    ("ship=%.0f,%.0f"):format(ship_body:getPosition()),
    ("saved=" .. tostring(state.saved)),
  }, " ") .. "\n"
  love.filesystem.write("run.log", log)
  love.graphics.captureScreenshot("frame.png")
  print("LOVE Native L2: " .. log)
  quit_after = love.timer.getTime() + 0.5
end

local function spawn_star(x, y)
  local body = love.physics.newBody(world, x, y, "dynamic")
  body:setLinearVelocity(love.math.random(-80, 80), love.math.random(-40, 40))
  local shape = love.physics.newCircleShape(8)
  local fixture = love.physics.newFixture(body, shape, 1)
  fixture:setRestitution(0.8)
  fixture:setUserData({ kind = "star", id = state.spawned })
  state.spawned = state.spawned + 1
  stars[#stars + 1] = body
end

function love.load()
  love.window.setTitle("LOVE Native - L2 Starfall")
  love.window.setMode(VW, VH, { resizable = true, vsync = 0 })
  love.graphics.setBackgroundColor(0.02, 0.02, 0.05)
  love.math.setRandomSeed(20261221)

  -- Images, quads and fonts (all through love.filesystem: the game ships them
  -- next to the executable).
  images = { ship = love.graphics.newImage("assets/sprites.png"),
             sheet = love.graphics.newImage("assets/sheet.png") }
  images.ship:setFilter("nearest", "nearest")
  quads = {}
  for i = 0, 3 do
    quads[#quads + 1] = love.graphics.newQuad(i * 16, 0, 16, 16,
      images.sheet:getDimensions())
  end
  flame_quad = quads[1]
  fonts = { small = love.graphics.newFont(14), big = love.graphics.newFont(22) }
  state.font_sizes = 2

  -- Audio: an effect and a looping music track.
  sounds = { blip = love.audio.newSource("assets/blip.wav", "static"),
             music = love.audio.newSource("assets/music.wav", "stream") }
  sounds.music:setLooping(true)
  sounds.music:setVolume(0.4)
  sounds.music:play()

  -- Canvas and shader.
  canvas = love.graphics.newCanvas(VW, VH)
  state.canvas_ok = canvas ~= nil
  shader = love.graphics.newShader([[
    extern number time;
    vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
      vec4 p = Texel(tex, tc);
      vec2 c = love_ScreenSize.xy * 0.5;
      float d = distance(sc, c) / length(c);
      p.rgb *= 1.0 - 0.55 * d * d;
      p.rgb += 0.03 * sin(time * 2.0 + sc.y * 0.08);
      return p * color;
    }
  ]])
  state.shader_ok = shader ~= nil

  -- Physics: gravity down, walls, and the ship as a kinematic sensor.
  world = love.physics.newWorld(0, 260, true)
  world:setCallbacks(function(a, b)
    local ua, ub = a:getUserData(), b:getUserData()
    state.contacts = state.contacts + 1
    local star
    if ua and ua.kind == "star" and ub and ub.kind == "ship" then star = a
    elseif ub and ub.kind == "star" and ua and ua.kind == "ship" then star = b end
    if star then
      to_destroy[#to_destroy + 1] = star:getBody()
      state.collected = state.collected + 1
      state.score = state.score + 1
      camera.shake = 6
      sounds.blip:stop(); sounds.blip:play()
      state.blips = state.blips + 1
    end
  end)
  local floor = love.physics.newBody(world, VW / 2, VH + 8, "static")
  local floor_shape = love.physics.newRectangleShape(VW, 16)
  local floor_fixture = love.physics.newFixture(floor, floor_shape)
  floor_fixture:setUserData({ kind = "wall" })
  walls[#walls + 1] = floor
  for _, x in ipairs({ -8, VW + 8 }) do
    local wall = love.physics.newBody(world, x, VH / 2, "static")
    local shape = love.physics.newRectangleShape(16, VH * 2)
    local fixture = love.physics.newFixture(wall, shape)
    fixture:setUserData({ kind = "wall" })
    walls[#walls + 1] = wall
  end

  ship_body = love.physics.newBody(world, VW / 2, VH - 40, "kinematic")
  -- A wide collector: the game is catching falling stars, so the ship is a
  -- paddle-like sensor, not a pinpoint.
  local ship_shape = love.physics.newRectangleShape(96, 16)
  ship_fixture = love.physics.newFixture(ship_body, ship_shape)
  ship_fixture:setSensor(true)
  ship_fixture:setUserData({ kind = "ship" })

  -- Persistence: the high score of a previous run.
  local saved = love.filesystem.read(HIGHSCORE_FILE)
  state.highscore_loaded = tonumber(saved or "") or 0

  -- A first batch of stars so the scene is alive immediately.
  for i = 1, 5 do
    spawn_star(80 + i * 90, 60 + i * 20)
  end
end

function love.update(dt)
  state.frames = state.frames + 1
  state.elapsed = state.elapsed + dt
  dt = math.min(dt, 0.05)

  local ship_x, ship_y = ship_body:getPosition()
  local speed = 260
  if love.keyboard.isDown("left") then ship_x = ship_x - speed * dt end
  if love.keyboard.isDown("right") then ship_x = ship_x + speed * dt end
  ship_body:setPosition(clamp(ship_x, 30, VW - 30), VH - 40)

  world:update(dt)
  -- Collected stars are deactivated, never destroyed during a contact
  -- callback; dropping the reference lets the collector remove them.  (This
  -- also keeps the game runnable on every LÖVE 11.x: Body:destroy is not in
  -- all of them.)
  for _, body in ipairs(to_destroy) do body:setActive(false) end
  to_destroy = {}
  do
    local kept = {}
    for _, b in ipairs(stars) do
      if b:isActive() and b:getY() < VH + 40 then kept[#kept + 1] = b end
    end
    stars = kept
  end

  -- Spawn a star now and then (seeded: the same run in the reference).
  if state.frames % 45 == 0 then spawn_star(40 + love.math.random(0, VW - 80), -10) end

  -- Animation: one quad per 0.12 s.
  anim = anim + dt
  while anim >= 0.12 do
    anim = anim - 0.12
    state.anim_frames = state.anim_frames + 1
    flame_quad = quads[state.anim_frames % #quads + 1]
  end

  -- Camera: follow the ship a little, decay the shake.
  local sx = ship_body:getX()
  camera.x = camera.x + ((sx - VW / 2) * 0.15 - camera.x) * math.min(1, dt * 4)
  camera.shake = math.max(0, camera.shake - dt * 30)

  if AUTO_FRAMES > 0 and state.frames >= AUTO_FRAMES then finish("frames") end
  if quit_after and love.timer.getTime() >= quit_after then love.event.quit(0) end
end

-- The star field is drawn into a canvas once and reused: the canvas is real
-- off-screen rendering, not a copy of the screen.
local starfield
local function draw_starfield()
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0.02, 0.02, 0.06, 1)
  for i = 1, 70 do
    local x = (i * 97) % VW
    local y = (i * 53) % VH
    local b = 0.3 + 0.5 * ((i * 37) % 10) / 10
    love.graphics.setColor(b, b, 1, 1)
    love.graphics.circle("fill", x, y, 1 + (i % 3) * 0.5)
  end
  love.graphics.setCanvas()
end

function love.draw()
  if not starfield then starfield = true; draw_starfield() end
  local scale, ox, oy = viewport()
  love.graphics.push()
  love.graphics.translate(ox, oy)
  love.graphics.scale(scale)
  love.graphics.setScissor(ox, oy, VW * scale, VH * scale)

  -- The star field through the shader (a real canvas + a real shader).
  shader:send("time", love.timer.getTime())
  love.graphics.setShader(shader)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(canvas)
  love.graphics.setShader()

  -- World space: the camera transform.
  love.graphics.push()
  local shake = camera.shake
  love.graphics.translate(-camera.x + (love.math.random() - 0.5) * shake,
                          (love.math.random() - 0.5) * shake)

  for _, body in ipairs(stars) do
    if body:isActive() then
      love.graphics.setColor(1, 0.85, 0.3, 1)
      love.graphics.circle("fill", body:getX(), body:getY(), 8)
    end
  end
  local sx, sy = ship_body:getPosition()
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(images.ship, sx - 16, sy - 16)
  love.graphics.draw(images.sheet, flame_quad, sx - 8, sy + 8)
  love.graphics.pop()
  love.graphics.setScissor()

  -- HUD: two font sizes.
  love.graphics.setFont(fonts.big)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.print("Starfall  " .. state.score, 16, 12)
  love.graphics.setFont(fonts.small)
  local message = "high score " .. math.max(state.score, state.highscore_loaded) ..
    "  -  arrows / mouse move, click spawns, escape quits"
  love.graphics.print(message, 16, 42, 0, 1, 1)
  local _, wrapped = fonts.small:getWrap(message, VW - 32)
  love.graphics.print("lines " .. #wrapped .. "  fps " .. love.timer.getFPS(),
    16, 42 + #wrapped * fonts.small:getHeight() + 4)
  love.graphics.pop()
end

function love.keypressed(key)
  state.keys = state.keys + 1
  if key == "escape" then finish("escape") end
end

function love.mousemoved(x, y)
  state.mouse_moves = state.mouse_moves + 1
  -- Aim the ship with the mouse, in virtual coordinates.
  local scale, ox = viewport()
  ship_body:setPosition(clamp((x - ox) / scale, 30, VW - 30), VH - 40)
end

function love.mousepressed(x, y, button)
  if button ~= 1 then return end
  state.clicks = state.clicks + 1
  local scale, ox, oy = viewport()
  spawn_star((x - ox) / scale, (y - oy) / scale)
end

function love.resize(w, h)
  state.resizes = state.resizes + 1
  -- %d: the reference (LuaJIT numbers) and LuaNC must log the same text.
  state.resize_last = string.format("%dx%d", w, h)
end

function love.quit()
  finish("quit")
end
