state.frames = state.frames + 1
local points = physics(event.speed, event.mass)
state.score = state.score + points
state.order = (state.order * 10 + event.id) % 1000
return state.frames, state.score, points
