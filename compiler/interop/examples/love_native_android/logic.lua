-- Native game logic module: a second compiled Lua module required by main.
-- Kept small and pure so both conventional LOVE and LuaNC AOT execute the
-- same arithmetic.
local M = {}

M.VW = 640
M.VH = 480

function M.letterbox(ww, wh)
  local scale = math.min(ww / M.VW, wh / M.VH)
  if scale <= 0 then scale = 1 end
  return scale, (ww - M.VW * scale) * 0.5, (wh - M.VH * scale) * 0.5
end

function M.clamp(v, lo, hi)
  if v < lo then return lo elseif v > hi then return hi else return v end
end

function M.touch_to_virtual(x, y)
  local ww, wh = love.graphics.getDimensions()
  local scale, ox, oy = M.letterbox(ww, wh)
  return (x - ox) / scale, (y - oy) / scale
end

-- Score step for a new touch/key: deterministic and observable.
function M.award(state, amount)
  state.score = state.score + (amount or 1)
  return state.score
end

return M
