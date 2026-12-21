-- Static resolution of `load` (G4.2).
--
-- A call `load("literal")` (or with name/mode/env) is rewritten, before
-- scope resolution, into the equivalent native closure:
--
--   load(s)                 ->  function(...) <s> end
--   load(s, n, m, env)      ->  (function(__e) return function(...)
--                                 local _ENV = __e; <s> end end)(env)
--
-- so the chunk is compiled ahead of time by the ordinary pipeline and
-- each evaluation of the call creates fresh, independent closures (with
-- a fresh _ENV upvalue when an environment is given).  The rewrite only
-- happens when it is provably the standard `load`:
--
--   * `load` is never declared or assigned anywhere in the program (a
--     shadowing local, a parameter, a loop variable, `load = f`,
--     `t.load = f` or `t["load"] = f` all disable it);
--   * the first argument is a string literal and the mode (if literal)
--     allows text chunks;
--   * without an explicit environment, `_ENV` is not shadowed at the
--     call site, so the chunk sees the real global environment.
--
-- A chunk that does not even parse is replaced by a call returning
-- `nil, <diagnostic>` like the reference's failed load (the message text
-- is LuaNC's, not the reference's).  A non-literal chunk, a binary-only
-- mode or a shadowed `load` keep the strict-mode runtime error.

local parser = require("luanc.frontend.parser")

local M = {}

local MAX_DEPTH = 10

-- Keys that belong to resolution output, not to the syntax tree.
local SKIP_FIELDS = { binding = true, scope = true, info = true, parent = true, upvalues = true }

local function names_contain(list, name)
  for _, item in ipairs(list or {}) do
    if item == name then return true end
    if type(item) == "table" and item.name == name then return true end
  end
  return false
end

-- True when `chunk` declares or assigns `load` anywhere (conservative:
-- any possible rebinding disables the rewrite for the whole program).
function M.load_reassigned(chunk)
  local found = false
  local function scan(node)
    if found or type(node) ~= "table" then return end
    local kind = node.kind
    if kind == "Local" and names_contain(node.names, "load") then found = true; return end
    if kind == "Function" and names_contain(node.params, "load") then found = true; return end
    if kind == "NumericFor" and node.name == "load" then found = true; return end
    if kind == "GenericFor" and names_contain(node.names, "load") then found = true; return end
    if kind == "Assign" then
      for _, target in ipairs(node.targets or {}) do
        if target.kind == "Name" and target.name == "load" then found = true; return end
        if target.kind == "Index" and target.key and target.key.kind == "String"
           and target.key.value == "load" then found = true; return end
      end
    end
    for k, v in pairs(node) do
      if not SKIP_FIELDS[k] and type(v) == "table" then
        if v.kind then scan(v) else for _, item in ipairs(v) do scan(item) end end
      end
    end
  end
  scan(chunk)
  return found
end

-- Declarations that shadow a name for the rest of a block.
local function shadows(stat, name)
  if stat.kind == "Local" then return names_contain(stat.names, name) end
  if stat.kind == "NumericFor" then return stat.name == name end
  if stat.kind == "GenericFor" then return names_contain(stat.names, name) end
  return false
end

local function quote(s) return string.format("%q", s) end

local rewrite_chunk  -- forward

-- Replaces the `load(...)` call at `node` when it is statically
-- resolvable.  Returns the replacement expression or nil.
local function rewrite_call(node, state)
  local callee = node.callee
  if not callee or callee.kind ~= "Name" or callee.name ~= "load" then return nil end
  if state.load_shadowed then return nil end
  local args = node.args or {}
  local first = args[1]
  if not first or first.kind ~= "String" then return nil end
  local mode = args[3]
  if mode and mode.kind == "String" and not mode.value:find("t", 1, true) then return nil end
  if mode and mode.kind ~= "String" and mode.kind ~= "Nil" then return nil end
  local env = args[4]
  if env and env.kind == "Nil" then env = nil end
  if not env and state.env_shadowed then return nil end
  if state.depth >= MAX_DEPTH then return nil end

  local chunkname = args[2] and args[2].kind == "String" and args[2].value or nil
  local ok, sub = pcall(parser.parse, first.value, chunkname or ("[string \"" .. first.value:sub(1, 40) .. "\"]"))
  if not ok then
    -- The reference's load returns nil plus the syntax error.
    local template = "local __luanc_x = (function() return nil, " .. quote(tostring(sub)) .. " end)()"
    local wrapper = parser.parse(template, "@static-load")
    state.counter.n = state.counter.n + 1
    return wrapper.block.stats[1].exprs[1]
  end
  -- Nested loads inside the chunk: after the rewrite, _ENV is a local of
  -- the wrapper when an explicit environment was given.
  local inner_state = {
    depth = state.depth + 1,
    load_shadowed = state.load_shadowed,
    env_shadowed = env ~= nil or state.env_shadowed,
    counter = state.counter,
  }
  rewrite_chunk(sub, inner_state)

  local template
  if env then
    template = "local __luanc_x = (function(__luanc_env) return function(...) " ..
      "local _ENV = __luanc_env end end)(__luanc_default_env)"
  else
    template = "local __luanc_x = function(...) end"
  end
  local wrapper = parser.parse(template, "@static-load")
  local expr = wrapper.block.stats[1].exprs[1]
  if env then
    expr.args[1] = env
    local outer = expr.callee.expr
    local inner = outer.body.stats[1].exprs[1]
    for _, stat in ipairs(sub.block.stats) do
      inner.body.stats[#inner.body.stats + 1] = stat
    end
  else
    for _, stat in ipairs(sub.block.stats) do
      expr.body.stats[#expr.body.stats + 1] = stat
    end
  end
  state.counter.n = state.counter.n + 1
  return expr
end

local function rewrite_node(node, state)
  if type(node) ~= "table" then return nil end
  if node.kind == "Call" then
    local replacement = rewrite_call(node, state)
    if replacement then return replacement end
  end
  if node.kind == "Block" then
    local block_state = {
      depth = state.depth,
      load_shadowed = state.load_shadowed,
      env_shadowed = state.env_shadowed,
      counter = state.counter,
    }
    local stats = node.stats
    for i = 1, #stats do
      local replacement = rewrite_node(stats[i], block_state)
      if replacement then stats[i] = replacement end
      if shadows(stats[i], "load") then block_state.load_shadowed = true end
      if shadows(stats[i], "_ENV") then block_state.env_shadowed = true end
    end
    return nil
  end
  if node.kind == "Function" then
    local fn_state = {
      depth = state.depth,
      load_shadowed = state.load_shadowed or names_contain(node.params, "load"),
      env_shadowed = state.env_shadowed or names_contain(node.params, "_ENV"),
      counter = state.counter,
    }
    for k, v in pairs(node) do
      if not SKIP_FIELDS[k] and type(v) == "table" then
        if v.kind then
          local replacement = rewrite_node(v, fn_state)
          if replacement then node[k] = replacement end
        else
          for i, item in ipairs(v) do
            local replacement = rewrite_node(item, fn_state)
            if replacement then v[i] = replacement end
          end
        end
      end
    end
    return nil
  end
  for k, v in pairs(node) do
    if not SKIP_FIELDS[k] and type(v) == "table" then
      if v.kind then
        local replacement = rewrite_node(v, state)
        if replacement then node[k] = replacement end
      else
        for i, item in ipairs(v) do
          local replacement = rewrite_node(item, state)
          if replacement then v[i] = replacement end
        end
      end
    end
  end
  return nil
end

function rewrite_chunk(chunk, state)
  state = state or {}
  state.depth = state.depth or 0
  state.load_shadowed = state.load_shadowed or false
  state.env_shadowed = state.env_shadowed or false
  state.counter = state.counter or { n = 0 }
  rewrite_node(chunk, state)
  return state.counter.n
end

-- Rewrites every resolvable load in a parsed chunk (in place) and
-- returns how many calls were replaced.
function M.rewrite(chunk, opts)
  opts = opts or {}
  if opts.unsafe then return 0 end
  return rewrite_chunk(chunk, { depth = 0 })
end

return M
