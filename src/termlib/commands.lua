-- TermLib: commands, configurable keybindings and a command-palette model.
--
--   local commands = tui.commands.new()
--   commands:register("save", {
--     description = "Save the document",
--     keys = { "ctrl+s" },
--     run = function() editor:save(path) end,
--   })
--   app:set_commands(commands)   -- global shortcuts before focused widgets
--
-- A command is an ordinary table {name, description, run, group, enabled};
-- a binding is a chord string ("ctrl+shift+p", "f1", "alt+enter"). Instances
-- hold their own registry, so several applications in one process never
-- share shortcuts.

local M = {}

local Commands = {}
Commands.__index = Commands

--- Chord string for a key event ("ctrl+shift+p").
function M.chord(event)
  local parts = {}
  if event.ctrl then parts[#parts + 1] = "ctrl" end
  if event.alt then parts[#parts + 1] = "alt" end
  if event.shift then parts[#parts + 1] = "shift" end
  parts[#parts + 1] = tostring(event.key or "")
  return table.concat(parts, "+")
end

function M.new()
  return setmetatable({ registry = {}, bindings = {} }, Commands)
end

M.Commands = Commands

--- Register a command. `spec.keys` binds its default shortcuts.
function Commands:register(name, spec)
  assert(type(name) == "string" and name ~= "", "command name must be a string")
  spec = spec or {}
  local command = {
    name = name,
    description = spec.description or "",
    group = spec.group or "general",
    run = spec.run or spec.handler,
    enabled = spec.enabled,
  }
  self.registry[name] = command
  for _, key in ipairs(spec.keys or {}) do self:bind(key, name) end
  return command
end

function Commands:get(name)
  return self.registry[name]
end

function Commands:exists(name)
  return self.registry[name] ~= nil
end

--- Commands sorted by name, optionally filtered by group or name prefix.
function Commands:list(filter)
  filter = filter or {}
  local out = {}
  for name, command in pairs(self.registry) do
    local keep = true
    if filter.group and command.group ~= filter.group then keep = false end
    if filter.prefix and name:sub(1, #filter.prefix) ~= filter.prefix then keep = false end
    if filter.enabled and command.enabled == false then keep = false end
    if keep then out[#out + 1] = command end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

function Commands:bind(key, name)
  key = tostring(key)
  for _, binding in ipairs(self.bindings) do
    if binding.key == key and binding.command == name then return end
  end
  self.bindings[#self.bindings + 1] = { key = key, command = name }
end

function Commands:unbind(key, name)
  key = tostring(key)
  for i = #self.bindings, 1, -1 do
    local binding = self.bindings[i]
    if binding.key == key and (not name or binding.command == name) then
      table.remove(self.bindings, i)
    end
  end
end

--- Chord bound to a command (first binding), or nil.
function Commands:key_of(name)
  for _, binding in ipairs(self.bindings) do
    if binding.command == name then return binding.key end
  end
  return nil
end

function Commands:bindings()
  local out = {}
  for i, binding in ipairs(self.bindings) do out[i] = { key = binding.key, command = binding.command } end
  return out
end

--- Run a command by name with optional arguments. Returns its result, or
-- nil when the command does not exist or is disabled.
function Commands:run(name, ...)
  local command = self.registry[name]
  if not command or command.enabled == false or not command.run then return nil end
  return command.run(...)
end

--- Dispatch a key event to the first enabled command bound to its chord.
-- Returns the command result when one ran, nil otherwise.
function Commands:handle(event)
  if not event or event.type ~= "key" then return nil end
  local key = M.chord(event)
  for _, binding in ipairs(self.bindings) do
    if binding.key == key then
      local command = self.registry[binding.command]
      if command and command.enabled ~= false and command.run then
        local result = command.run(event)
        -- A command that ran counts as handled even if it returns nil.
        return result == nil and true or result, binding.command
      end
    end
  end
  return nil
end

--- Commands matching a palette query (case-insensitive substring of the
-- name or description), sorted by name.
function Commands:palette(query)
  query = (query or ""):lower()
  local out = {}
  for _, command in ipairs(self:list()) do
    if command.enabled ~= false then
      local haystack = (command.name .. " " .. command.description):lower()
      if query == "" or haystack:find(query, 1, true) then out[#out + 1] = command end
    end
  end
  return out
end

return M
