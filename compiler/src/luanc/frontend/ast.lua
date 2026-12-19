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
-- skip the node's children.
function M.walk(node, visit, parent)
  if type(node) ~= "table" then return end
  local descend = visit(node, parent)
  if descend == false then return end
  local children = {}
  for _, v in pairs(node) do
    if type(v) == "table" and v.kind then
      children[#children + 1] = v
    elseif type(v) == "table" then
      for _, inner in pairs(v) do
        if type(inner) == "table" and inner.kind then
          children[#children + 1] = inner
        elseif type(inner) == "table" then
          for _, deepest in pairs(inner) do
            if type(deepest) == "table" and deepest.kind then
              children[#children + 1] = deepest
            end
          end
        end
      end
    end
  end
  for _, child in ipairs(children) do
    M.walk(child, visit, node)
  end
end

return M
