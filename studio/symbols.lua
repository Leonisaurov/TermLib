-- Studio: LSP document symbols as one flat, navigable list.
--
-- A server answers textDocument/documentSymbol with either a tree of
-- DocumentSymbol ({name, kind, range, children}) or a flat list of
-- SymbolInformation ({name, kind, location = {uri, range}}). Both become the
-- same list with a depth for indentation; nothing else is interpreted, and a
-- symbol without a name or a range is dropped rather than guessed.

local M = {}

M.KINDS = {
  [1] = "File", [2] = "Module", [3] = "Namespace", [4] = "Package",
  [5] = "Class", [6] = "Method", [7] = "Property", [8] = "Field",
  [9] = "Constructor", [10] = "Enum", [11] = "Interface", [12] = "Function",
  [13] = "Variable", [14] = "Constant", [15] = "String", [16] = "Number",
  [17] = "Boolean", [18] = "Array", [19] = "Object", [20] = "Key",
  [21] = "Null", [22] = "EnumMember", [23] = "Struct", [24] = "Event",
  [25] = "Operator", [26] = "TypeParameter",
}

--- One flat entry per symbol: { name, kind, depth, line, character }.
-- line/character are the 0-based LSP position of the symbol's range start,
-- ready for goto_position.
function M.flatten(result)
  local out = {}
  local function add(item, depth)
    if type(item) ~= "table" then return end
    local range = item.range or (item.location and item.location.range)
    if item.name and range and range.start then
      out[#out + 1] = {
        name = tostring(item.name),
        kind = M.KINDS[item.kind] or "Symbol",
        depth = depth,
        line = range.start.line or 0,
        character = range.start.character or 0,
      }
    end
    for _, child in ipairs(item.children or {}) do add(child, depth + 1) end
  end
  for _, item in ipairs(result or {}) do add(item, 0) end
  return out
end

--- The list label: indented name, kind and 1-based line.
function M.label(entry)
  return string.rep("  ", entry.depth or 0) .. entry.name
    .. "  (" .. entry.kind .. ", line " .. tostring((entry.line or 0) + 1) .. ")"
end

return M
