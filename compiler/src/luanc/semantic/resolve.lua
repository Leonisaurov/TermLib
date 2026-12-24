-- Lexical scope resolution for Lua 5.4.
--
-- Annotates the AST in place:
--   * every Name gets `.binding`:
--       { kind = "local",  decl = <decl> }
--       { kind = "upval",  index = n, upvalue = <descriptor> }
--       { kind = "global", env = <binding of _ENV>, name = "x" }
--   * every Function (and the root Chunk) gets `.info`, a function record
--     with parameters, locals, upvalue descriptors, slot count, children.
--
-- Model
--   * Globals are sugar for `_ENV.name`.  The main chunk starts with an
--     implicit local `_ENV` bound to the global table, so a user
--     `local _ENV = ...` shadows it exactly like in the reference
--     implementation.
--   * Captured locals are boxed later (see docs/decisions.md, D-005):
--     the resolver only marks `decl.captured = true`.
--   * Local slots are never reused by the resolver; the IR lowering
--     allocates temporaries after the locals.

local diagnostics = require("luanc.frontend.diagnostics")

local M = {}

local MAX_LOCALS = 200   -- LUAI_MAXVARS
local MAX_UPVALUES = 255 -- MAXUPVAL

local Resolver = {}
Resolver.__index = Resolver

local function new_function(parent, ast, is_main)
  return {
    id = nil,
    parent = parent,
    ast = ast,
    is_main = is_main or false,
    is_vararg = false,
    params = {},
    locals = {},
    scopes = {},
    upvalues = {},
    next_slot = 0,     -- high-water mark of local slots (the frame size)
    slot_free = {},    -- slots returned by closed scopes, kept sorted
    active = 0,
    children = {},
  }
end

function Resolver:enter_scope(fn)
  fn.scopes[#fn.scopes + 1] = { decls = {} }
end

function Resolver:leave_scope(fn)
  local scope = table.remove(fn.scopes)
  if scope then
    for _, decl in ipairs(scope.decls) do
      if decl.counts then fn.active = fn.active - 1 end
      -- A local's slot is free once its scope ends: later statements in the
      -- same function reuse it (the reference's freereg), so a function
      -- with many sequential scopes does not exhaust the register file.
      local free = fn.slot_free
      local at = #free + 1
      for k = 1, #free do
        if free[k] > decl.slot then at = k; break end
      end
      table.insert(free, at, decl.slot)
    end
  end
end

function Resolver:find_local(fn, name)
  for s = #fn.scopes, 1, -1 do
    local decls = fn.scopes[s].decls
    for i = #decls, 1, -1 do
      if decls[i].name == name then return decls[i] end
    end
  end
  return nil
end

-- The original declaration behind a binding, following the upvalue chain:
-- an assignment to a captured <const>/<close> is as illegal as a direct one.
local function root_decl(binding)
  while binding do
    if binding.kind == "local" then return binding.decl end
    if binding.kind ~= "upval" then return nil end
    binding = binding.upvalue and binding.upvalue.from
  end
  return nil
end

-- Finds a binding for `name` inside `fn`, capturing through the parent
-- chain when needed.  Returns a binding in `fn`'s own terms.
function Resolver:find_binding(fn, name)
  local decl = self:find_local(fn, name)
  if decl then return { kind = "local", decl = decl } end
  for i, uv in ipairs(fn.upvalues) do
    if uv.name == name then return { kind = "upval", index = i, upvalue = uv } end
  end
  if not fn.parent then return nil end
  local src = self:find_binding(fn.parent, name)
  if not src then return nil end
  -- Reuse an existing upvalue for the same source variable.
  for i, uv in ipairs(fn.upvalues) do
    local same
    if src.kind == "local" then
      same = uv.from.kind == "local" and uv.from.decl == src.decl
    else
      same = uv.from.kind == "upval" and uv.from.index == src.index
    end
    if same then return { kind = "upval", index = i, upvalue = uv } end
  end
  if #fn.upvalues >= MAX_UPVALUES then
    self:error(fn.ast, "too many upvalues (limit is " .. MAX_UPVALUES ..
      ") in function at line " .. tostring(fn.ast and fn.ast.line or "?"))
  end
  local uv = { name = name, from = src }
  fn.upvalues[#fn.upvalues + 1] = uv
  if src.kind == "local" then src.decl.captured = true end
  return { kind = "upval", index = #fn.upvalues, upvalue = uv }
end

function Resolver:error(node, message)
  diagnostics.raise("semantic", self.chunkname, node and node.line, node and node.col, message)
end

function Resolver:declare(fn, name, attrib, node, counts)
  if counts ~= false and fn.active + 1 > MAX_LOCALS then
    self:error(node, "too many local variables (limit is " .. MAX_LOCALS .. ")")
  end
  local slot
  if #fn.slot_free > 0 then
    slot = table.remove(fn.slot_free, 1)  -- the lowest free slot
  else
    slot = fn.next_slot
    fn.next_slot = fn.next_slot + 1
  end
  local decl = {
    name = name,
    slot = slot,
    captured = false,
    attrib = attrib,
    fn = fn,
    line = node and node.line,
    counts = counts ~= false,
  }
  if decl.counts then fn.active = fn.active + 1 end
  fn.locals[#fn.locals + 1] = decl
  local scope = fn.scopes[#fn.scopes]
  scope.decls[#scope.decls + 1] = decl
  return decl
end

function Resolver:resolve_name(fn, node)
  local b = self:find_binding(fn, node.name)
  if b then
    node.binding = b
    return
  end
  local env = self:find_binding(fn, "_ENV")
  if not env then
    -- Cannot happen for trees rooted at the main chunk (implicit _ENV).
    self:error(node, "internal error: _ENV not visible")
  end
  node.binding = { kind = "global", env = env, name = node.name }
end

local function is_expr_list_last(n, total) return n == total end

function Resolver:resolve_expr_list(fn, exprs)
  for i, e in ipairs(exprs) do
    self:resolve_expr(fn, e, is_expr_list_last(i, #exprs))
  end
end

function Resolver:resolve_expr(fn, node, is_last)
  local kind = node.kind
  if kind == "Name" then
    self:resolve_name(fn, node)
  elseif kind == "Index" then
    self:resolve_expr(fn, node.obj)
    self:resolve_expr(fn, node.key)
  elseif kind == "Call" then
    self:resolve_expr(fn, node.callee)
    self:resolve_expr_list(fn, node.args)
  elseif kind == "Paren" then
    self:resolve_expr(fn, node.expr)
  elseif kind == "BinOp" then
    self:resolve_expr(fn, node.lhs)
    self:resolve_expr(fn, node.rhs)
  elseif kind == "UnOp" then
    self:resolve_expr(fn, node.expr)
  elseif kind == "Function" then
    self:resolve_function(fn, node)
  elseif kind == "Table" then
    for _, item in ipairs(node.items) do
      if item.kind == "keyed" then
        self:resolve_expr(fn, item.key)
        self:resolve_expr(fn, item.value)
      elseif item.kind == "named" then
        self:resolve_expr(fn, item.value)
      else
        self:resolve_expr(fn, item.value, item == node.items[#node.items])
      end
    end
  elseif kind == "Vararg" then
    if not fn.is_vararg then
      self:error(node, "cannot use '...' outside a vararg function")
    end
  end
  -- Nil/True/False/Number/String need no resolution.
end

function Resolver:resolve_function(parent, fnode)
  local fn = new_function(parent, fnode)
  parent.children[#parent.children + 1] = fn
  self.functions[#self.functions + 1] = fn
  fnode.info = fn
  fn.is_vararg = fnode.is_vararg
  self:enter_scope(fn)
  for _, pname in ipairs(fnode.params) do
    local decl = self:declare(fn, pname, nil, fnode)
    fn.params[#fn.params + 1] = decl
  end
  self:resolve_block(fn, fnode.body)
  self:leave_scope(fn)
end

function Resolver:resolve_block(fn, block)
  self:enter_scope(fn)
  for _, stat in ipairs(block.stats) do
    self:resolve_stat(fn, stat)
  end
  self:leave_scope(fn)
end

-- A name bound to a <const>/<close> variable cannot be assigned, through
-- the upvalue chain too; a field of it can.
function Resolver:check_assignable(target)
  if target.kind == "Name" and (target.binding.kind == "local" or target.binding.kind == "upval") then
    local decl = root_decl(target.binding)
    local attrib = decl and decl.attrib
    if attrib == "const" or attrib == "close" then
      self:error(target, "attempt to assign to const variable '" .. target.name .. "'")
    end
  end
end

function Resolver:resolve_stat(fn, stat)
  local kind = stat.kind
  if kind == "Local" then
    self:resolve_expr_list(fn, stat.exprs)
    local seen_close = false
    for _, spec in ipairs(stat.names) do
      local decl = self:declare(fn, spec.name, spec.attrib, spec)
      spec.decl = decl
      if spec.attrib == "close" then
        -- The reference allows a single to-be-closed variable per local
        -- list, in any position, with or without a value (nil closes
        -- nothing and a non-closable value is a runtime error).
        if seen_close then
          self:error(stat, "multiple to-be-closed variables in local list")
        end
        seen_close = true
      end
    end
  elseif kind == "LocalFunction" then
    local decl = self:declare(fn, stat.name, nil, stat)
    stat.decl = decl
    self:resolve_function(fn, stat.func)
  elseif kind == "Assign" then
    for _, target in ipairs(stat.targets) do
      self:resolve_expr(fn, target)
      self:check_assignable(target)
    end
    self:resolve_expr_list(fn, stat.exprs)
  elseif kind == "CallStat" then
    self:resolve_expr(fn, stat.call)
  elseif kind == "Do" then
    self:resolve_block(fn, stat.block)
  elseif kind == "While" then
    self:resolve_expr(fn, stat.cond)
    fn.loop_depth = (fn.loop_depth or 0) + 1
    self:resolve_block(fn, stat.block)
    fn.loop_depth = fn.loop_depth - 1
  elseif kind == "Repeat" then
    self:enter_scope(fn)
    fn.loop_depth = (fn.loop_depth or 0) + 1
    for _, s in ipairs(stat.block.stats) do self:resolve_stat(fn, s) end
    self:resolve_expr(fn, stat.cond)
    fn.loop_depth = fn.loop_depth - 1
    self:leave_scope(fn)
  elseif kind == "If" then
    for _, clause in ipairs(stat.clauses) do
      self:resolve_expr(fn, clause.cond)
      self:resolve_block(fn, clause.block)
    end
    if stat.elseblock then self:resolve_block(fn, stat.elseblock) end
  elseif kind == "NumericFor" then
    self:resolve_expr_list(fn, stat.exprs)
    self:enter_scope(fn)
    stat.decl = self:declare(fn, stat.name, nil, stat)
    fn.loop_depth = (fn.loop_depth or 0) + 1
    self:resolve_block(fn, stat.block)
    fn.loop_depth = fn.loop_depth - 1
    self:leave_scope(fn)
  elseif kind == "GenericFor" then
    self:resolve_expr_list(fn, stat.exprs)
    self:enter_scope(fn)
    stat.decls = {}
    for _, name in ipairs(stat.names) do
      stat.decls[#stat.decls + 1] = self:declare(fn, name, nil, stat)
    end
    fn.loop_depth = (fn.loop_depth or 0) + 1
    self:resolve_block(fn, stat.block)
    fn.loop_depth = fn.loop_depth - 1
    self:leave_scope(fn)
  elseif kind == "FunctionStat" then
    self:resolve_expr(fn, stat.target)
    -- `function f() end` is an assignment to f.
    self:check_assignable(stat.target)
    self:resolve_function(fn, stat.func)
  elseif kind == "Return" then
    self:resolve_expr_list(fn, stat.exprs)
  elseif kind == "Break" then
    if (fn.loop_depth or 0) == 0 then
      self:error(stat, "break outside a loop at line " .. tostring(stat.line))
    end
  elseif kind == "Goto" or kind == "Label" then
    -- Structural validation (label visibility, jumps into local scope)
    -- happens in the IR lowering, which owns the block structure.
  end
end

function M.resolve(chunk, chunkname)
  local resolver = setmetatable({
    chunkname = chunkname or chunk.source or "=(source)",
    functions = {},
    loop_depth = 0,
  }, Resolver)
  local root = new_function(nil, chunk, true)
  root.is_vararg = true -- the main chunk is vararg, like in the reference
  resolver.functions[#resolver.functions + 1] = root
  chunk.info = root
  resolver:enter_scope(root)
  local env = resolver:declare(root, "_ENV", nil, chunk, false)
  env.is_env = true
  root.env = env
  resolver:resolve_block(root, chunk.block)
  resolver:leave_scope(root)
  for i, fn in ipairs(resolver.functions) do
    fn.id = i - 1
  end
  return { functions = resolver.functions, root = root, chunk = chunk }
end

return M
