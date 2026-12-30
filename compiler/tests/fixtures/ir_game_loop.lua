local events = {
  { kind = "pickup", item = "coin", points = 2, amount = 1 },
  { kind = "enemy", item = "slime", points = 3, amount = 2 },
  { kind = "pickup", item = "gem", points = 4, amount = 1 },
  { kind = "enemy", item = "slime", points = 1, amount = 1 },
}

local function make_step(state)
  local updates = 0
  local function step(event)
    updates = updates + 1
    state.frames = state.frames + 1
    state.score = state.score + event.points
    state.inventory[event.item] = (state.inventory[event.item] or 0) + event.amount
    if event.kind == "pickup" then
      state.coins = state.coins + event.amount
    else
      state.bonus = state.bonus + updates
    end
  end
  local function call_count()
    return updates
  end
  return step, call_count
end

return function(frame_count)
  local state = {
    frames = 0,
    score = 0,
    coins = 0,
    bonus = 0,
    inventory = {},
  }
  local step, call_count = make_step(state)
  local frame = 1
  while frame <= frame_count do
    step(events[(frame - 1) % 4 + 1])
    frame = frame + 1
  end
  return state.frames, state.score, state.coins, state.bonus,
    state.inventory.coin or 0, state.inventory.gem or 0,
    state.inventory.slime or 0, call_count()
end
