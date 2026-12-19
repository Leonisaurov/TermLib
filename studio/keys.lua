-- Studio keybindings: chord normalization and the effective keymap.
--
-- A chord is "ctrl+alt+shift+key" with the modifiers in that fixed order and
-- the key lowercased, so a binding written by hand and an input event compare
-- equal. Per-project overrides (settings.keys) replace every default chord of
-- the action they name; an unknown action is ignored, never an error.

local M = {}

--- Normalized chord of one input event.
function M.chord_of(event)
  local parts = {}
  if event.ctrl then parts[#parts + 1] = "ctrl" end
  if event.alt then parts[#parts + 1] = "alt" end
  if event.shift then parts[#parts + 1] = "shift" end
  parts[#parts + 1] = tostring(event.key):lower()
  return table.concat(parts, "+")
end

--- Effective chord -> action map.
-- defaults: action -> chord or list of chords.
-- overrides: action -> list of chords (replaces that action's defaults).
-- known: optional set of valid action names.
function M.configure(defaults, overrides, known)
  local map = {}
  local function bind(chords, name)
    if type(chords) == "string" then chords = { chords } end
    for _, chord in ipairs(chords or {}) do map[chord:lower()] = name end
  end
  for name, chords in pairs(defaults) do bind(chords, name) end
  for name, chords in pairs(overrides or {}) do
    if not known or known[name] then
      for chord, bound in pairs(map) do
        if bound == name then map[chord] = nil end
      end
      bind(chords, name)
    end
  end
  return map
end

--- The action bound to one event, or nil.
function M.action_for(map, event)
  return map[M.chord_of(event)]
end

return M
