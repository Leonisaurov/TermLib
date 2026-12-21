-- LOVE Native L1 fixture: a small but complete original LÖVE game.
--
-- Runs unchanged in conventional LÖVE and in the AOT-compiled LOVE Native
-- executable: a real window, shape rendering, keyboard-controlled movement,
-- delta-time updates, simple collisions, text and a controlled close.
--
-- The automated run is deterministic enough for CI: after `AUTO_FRAMES`
-- frames it writes a state log and a framebuffer screenshot to the save
-- directory and quits.  Escape quits earlier.

local W, H = 640, 480
-- CI sets LOVE_NATIVE_AUTO_FRAMES to stop without input; a human run quits
-- with Escape (or the window close button).
local AUTO_FRAMES = tonumber(os.getenv("LOVE_NATIVE_AUTO_FRAMES") or "") or 0

local paddle = { x = W / 2 - 50, y = H - 30, w = 100, h = 14, speed = 320 }
local ball = { x = W / 2, y = H / 2, r = 14, dx = 170, dy = 130 }
local state = { frames = 0, elapsed = 0, keys = 0, moves = 0, bounces = 0,
                paddle_start = paddle.x, poison = "none" }

local finished = false
local quit_after = nil

local function finish(reason)
  if finished then return end
  finished = true
  local log = string.format(
    "reason=%s frames=%d elapsed=%.3f keys=%d moves=%d bounces=%d " ..
    "ball=%.1f,%.1f paddle=%.1f paddle_start=%.1f poison=%s\n",
    reason, state.frames, state.elapsed, state.keys, state.moves, state.bounces,
    ball.x, ball.y, paddle.x, state.paddle_start, state.poison)
  love.filesystem.write("run.log", log)
  -- The screenshot is taken at the end of the frame: quit a moment later so
  -- the file is written even on a fast software renderer.
  love.graphics.captureScreenshot("frame.png")
  print("LOVE Native run: " .. log)
  quit_after = love.timer.getTime() + 0.5
end

local function clamp(v, lo, hi)
  if v < lo then return lo elseif v > hi then return hi else return v end
end

local function collide()
  -- Circle against the paddle's top edge, as a simple swept AABB.
  local nx = clamp(ball.x, paddle.x, paddle.x + paddle.w)
  local ny = clamp(ball.y, paddle.y, paddle.y + paddle.h)
  local dx, dy = ball.x - nx, ball.y - ny
  if dx * dx + dy * dy <= ball.r * ball.r and ball.dy > 0 then
    ball.y = paddle.y - ball.r
    ball.dy = -math.abs(ball.dy)
    ball.dx = ball.dx + (ball.x - (paddle.x + paddle.w / 2)) * 2
    state.bounces = state.bounces + 1
  end
end

function love.load()
  love.window.setTitle("LOVE Native - L1")
  love.window.setMode(W, H, { resizable = false, vsync = 0 })
  love.graphics.setBackgroundColor(0.06, 0.07, 0.10)
end

function love.update(dt)
  state.frames = state.frames + 1
  state.elapsed = state.elapsed + dt
  dt = math.min(dt, 0.1)

  if love.keyboard.isDown("left") then
    paddle.x = paddle.x - paddle.speed * dt
  end
  if love.keyboard.isDown("right") then
    paddle.x = paddle.x + paddle.speed * dt
  end
  paddle.x = clamp(paddle.x, 0, W - paddle.w)

  ball.x = ball.x + ball.dx * dt
  ball.y = ball.y + ball.dy * dt
  if ball.x < ball.r or ball.x > W - ball.r then
    ball.dx = -ball.dx
    ball.x = clamp(ball.x, ball.r, W - ball.r)
    state.bounces = state.bounces + 1
  end
  if ball.y < ball.r then
    ball.dy = -ball.dy
    ball.y = ball.r
    state.bounces = state.bounces + 1
  end
  collide()
  if ball.y > H + ball.r then  -- missed: restart above the paddle
    ball.x, ball.y, ball.dy = W / 2, 80, math.abs(ball.dy)
  end

  if AUTO_FRAMES > 0 and state.frames >= AUTO_FRAMES then
    finish("frames")
  end
  if quit_after and love.timer.getTime() >= quit_after then
    love.event.quit(0)
  end
end

function love.draw()
  love.graphics.clear(0.06, 0.07, 0.10, 1)
  love.graphics.setColor(0.30, 0.80, 1.00, 1)
  love.graphics.circle("fill", ball.x, ball.y, ball.r)
  love.graphics.setColor(0.95, 0.55, 0.20, 1)
  love.graphics.rectangle("fill", paddle.x, paddle.y, paddle.w, paddle.h, 4, 4)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.print(string.format(
    "frame %d  fps %.1f  bounces %d  keys %d",
    state.frames, love.timer.getFPS(), state.bounces, state.keys), 12, 12)
  love.graphics.print("arrows move the paddle, escape quits", 12, 32)
end

function love.keypressed(key)
  state.keys = state.keys + 1
  -- Also nudge on the event itself: a synthetic key press is too short for
  -- isDown, and the automated run must show that input changed the state.
  if key == "left" then
    state.moves = state.moves + 1
    paddle.x = clamp(paddle.x - 24, 0, W - paddle.w)
  end
  if key == "right" then
    state.moves = state.moves + 1
    paddle.x = clamp(paddle.x + 24, 0, W - paddle.w)
  end
  -- Strict-AOT probe: a module that was not compiled ahead of time must be
  -- rejected by the loader rather than interpreted.
  if key == "p" then
    -- love.filesystem.load raises on a rejected chunk, like the reference
    -- does on a syntax error, so the probe is protected.
    local ok, chunk = pcall(love.filesystem.load, "poison.lua")
    state.poison = (ok and chunk) and "loaded" or "rejected"
  end
  if key == "escape" then finish("escape") end
end

function love.quit()
  finish("quit")
end
