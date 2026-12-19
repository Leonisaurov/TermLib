-- AST node kinds produced by the parser (Lua 5.4 grammar).
--
-- Every node is a plain table with a `kind` field and a source position
-- (`line`, `col`).  No methods are attached, so the tree can be serialized,
-- walked or compared structurally by any later stage.
--
-- Kinds
--   Chunk        { block }
--   Block        { stats }
--   Nil | True | False | Vararg                  {}
--   Number       { value = <number literal object from the lexer> }
--   String       { value = <decoded bytes> }
--   Name         { name }
--   Index        { obj, key }
--   Call         { callee, args, method? }
--   Paren        { expr }
--   BinOp        { op, lhs, rhs }
--   UnOp         { op, expr }
--   Function     { params = {names}, is_vararg, body }
--   Table        { items }        -- item kinds: "pos" {value}, "named" {name, value},
--                                --             "keyed" {key, value}
--   Local        { names = {{name, attrib}}, exprs }
--   Assign       { targets, exprs }
--   CallStat     { call }
--   Do           { block }
--   While        { cond, block }
--   Repeat       { block, cond }
--   If           { clauses = {{cond, block}}, elseblock? }
--   NumericFor   { name, exprs = {start, limit, step?}, block }
--   GenericFor   { names, exprs, block }
--   FunctionStat { target, is_method, func }
--   LocalFunction{ name, func }
--   Return       { exprs }
--   Break        {}
--   Goto         { name }
--   Label        { name }

local M = {}

function M.is(node, kind)
  return type(node) == "table" and node.kind == kind
end

-- Depth-first pre-order walk.  `visit(node, parent)` may return false to
-- skip the node's children.  Annotation keys added by later stages
-- (binding, info, decl, ...) are never traversed, which keeps the walk
-- acyclic after scope resolution.
local SKIP = { binding = true, info = true, decl = true, decls = true, env = true, upvalue = true }

local function collect_children(node)
  local out = {}
  local function add(v)
    if type(v) ~= "table" then return end
    if v.kind then
      out[#out + 1] = v
      return
    end
    -- A plain table is treated as a sequence of child nodes.  Metadata
    -- tables (local specs, declarations) have no `kind` and are ignored.
    for _, inner in ipairs(v) do
      if type(inner) == "table" and inner.kind then out[#out + 1] = inner end
    end
  end
  for k, v in pairs(node) do
    if not SKIP[k] then add(v) end
  end
  return out
end

function M.walk(node, visit, parent)
  if type(node) ~= "table" then return end
  local descend = visit(node, parent)
  if descend == false then return end
  for _, child in ipairs(collect_children(node)) do
    M.walk(child, visit, node)
  end
end

return M
