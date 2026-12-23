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
local diagnostics = require("luanc.frontend.diagnostics")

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

-- Lexical scopes of a loaded chunk, used to keep its free names bound to
-- _ENV when the chunk is inlined into the caller.  A chain of
-- { names = {...}, parent = ... }: `scope_has` walks it.
local function scope_add(scope, names)
  local set = {}
  for _, item in ipairs(names or {}) do
    local name = type(item) == "table" and (item[1] or item.name) or item
    if name then set[name] = true end
  end
  return { names = set, parent = scope }
end

local function scope_has(scope, name)
  while scope do
    if scope.names[name] then return true end
    scope = scope.parent
  end
  return false
end

local transform_block, transform_stat, transform_expr

local function transform_exprs(list, scope)
  for i = 1, #(list or {}) do list[i] = transform_expr(list[i], scope) end
end

local function transform_function(func, scope)
  transform_block(func.body, scope_add(scope, func.params))
end

transform_expr = function(node, scope)
  if type(node) ~= "table" or not node.kind then return node end
  local kind = node.kind
  if kind == "Name" then
    if node.name ~= "_ENV" and not scope_has(scope, node.name) then
      -- A free name is a global: _ENV.name, never a local of the caller.
      return {
        kind = "Index", line = node.line, col = node.col,
        obj = { kind = "Name", name = "_ENV", line = node.line, col = node.col },
        key = { kind = "String", value = node.name, line = node.line, col = node.col },
      }
    end
  elseif kind == "Index" then
    node.obj = transform_expr(node.obj, scope)
    node.key = transform_expr(node.key, scope)
  elseif kind == "Call" then
    node.callee = transform_expr(node.callee, scope)
    transform_exprs(node.args, scope)
  elseif kind == "Paren" then
    node.expr = transform_expr(node.expr, scope)
  elseif kind == "BinOp" then
    node.lhs = transform_expr(node.lhs, scope)
    node.rhs = transform_expr(node.rhs, scope)
  elseif kind == "UnOp" then
    node.expr = transform_expr(node.expr, scope)
  elseif kind == "Function" then
    transform_function(node, scope)
  elseif kind == "Table" then
    for _, item in ipairs(node.items or {}) do
      if item.kind == "pos" then
        item.value = transform_expr(item.value, scope)
      elseif item.kind == "keyed" then
        item.key = transform_expr(item.key, scope)
        item.value = transform_expr(item.value, scope)
      elseif item.kind == "named" then
        item.value = transform_expr(item.value, scope)
      end
    end
  end
  return node
end

transform_block = function(block, scope)
  local cur = scope
  for i, stat in ipairs(block.stats) do
    block.stats[i], cur = transform_stat(stat, cur)
  end
  return cur
end

transform_stat = function(stat, scope)
  local kind = stat.kind
  if kind == "Local" then
    transform_exprs(stat.exprs, scope)
    return stat, scope_add(scope, stat.names)
  elseif kind == "LocalFunction" then
    local inner = scope_add(scope, { stat.name })
    transform_function(stat.func, inner)
    return stat, inner
  elseif kind == "Assign" then
    for i = 1, #(stat.targets or {}) do stat.targets[i] = transform_expr(stat.targets[i], scope) end
    transform_exprs(stat.exprs, scope)
  elseif kind == "CallStat" then
    stat.call = transform_expr(stat.call, scope)
  elseif kind == "Do" then
    transform_block(stat.block, scope)
  elseif kind == "While" then
    stat.cond = transform_expr(stat.cond, scope)
    transform_block(stat.block, scope)
  elseif kind == "Repeat" then
    local inner = transform_block(stat.block, scope)
    stat.cond = transform_expr(stat.cond, inner)
  elseif kind == "If" then
    for _, clause in ipairs(stat.clauses or {}) do
      clause.cond = transform_expr(clause.cond, scope)
      transform_block(clause.block, scope)
    end
    if stat.elseblock then transform_block(stat.elseblock, scope) end
  elseif kind == "NumericFor" then
    transform_exprs(stat.exprs, scope)
    transform_block(stat.block, scope_add(scope, { stat.name }))
  elseif kind == "GenericFor" then
    transform_exprs(stat.exprs, scope)
    transform_block(stat.block, scope_add(scope, stat.names))
  elseif kind == "FunctionStat" then
    stat.target = transform_expr(stat.target, scope)
    transform_function(stat.func, scope)
  elseif kind == "Return" then
    transform_exprs(stat.exprs, scope)
  end
  return stat, scope
end

-- Inlines the chunk's statements keeping its independence: every free name
-- becomes _ENV.name, so a local of the enclosing function can never be
-- captured by the loaded chunk (Quality Lab QA-025).
local function protect_free_names(block)
  transform_block(block, { names = {}, parent = nil })
end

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
  -- no_shebang: load() does not skip a '#' first line (only loadfile does).
  -- The chunk name is the raw source (or the caller's name), like the
  -- reference: diagnostics render it as [string "..."] themselves.
  local ok, sub = pcall(parser.parse, first.value, chunkname or first.value,
    { no_shebang = true })
  if not ok then
    -- The reference's load returns nil plus the syntax error, in its own
    -- message format.
    local style = diagnostics.style
    diagnostics.set_style("reference")
    local text = tostring(sub)
    diagnostics.set_style(style)
    local template = "local __luanc_x = (function() return nil, " .. quote(text) .. " end)()"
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
  protect_free_names(sub.block)

  local template
  if env then
    template = "local __luanc_x = (function(_ENV) return function(...) " ..
      "local _ENV = _ENV end end)(__luanc_default_env)"
  else
    -- The chunk runs with the global environment even when it is inlined
    -- next to locals of the caller with the same names as its globals.
    template = "local __luanc_x = function(...) local _ENV = _ENV end"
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
