-- L1 target fixture for LOVE_NATIVE.md: a minimal original LÖVE game with a
-- window, drawing, input and an update loop.  It is not runnable in this
-- branch (the LÖVE build is a roadmap phase); it defines what L1 must run.
local ball = { x = 320, y = 240, dx = 140, dy = 100, r = 24 }

function love.load()
  love.window.setTitle("LOVE Native - minimal")
  love.window.setMode(640, 480, { resizable = false })
end

function love.update(dt)
  ball.x = ball.x + ball.dx * dt
  ball.y = ball.y + ball.dy * dt
  if ball.x < ball.r or ball.x > 640 - ball.r then
    ball.dx = -ball.dx
    ball.x = math.max(ball.r, math.min(640 - ball.r, ball.x))
  end
  if ball.y < ball.r or ball.y > 480 - ball.r then
    ball.dy = -ball.dy
    ball.y = math.max(ball.r, math.min(480 - ball.r, ball.y))
  end
end

function love.draw()
  love.graphics.clear(0.08, 0.09, 0.12, 1)
  love.graphics.setColor(0.30, 0.80, 1.00, 1)
  love.graphics.circle("fill", ball.x, ball.y, ball.r)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.print(string.format("fps %.1f", love.timer.getFPS()), 10, 10)
end

function love.keypressed(key)
  if key == "escape" then love.event.quit() end
end
