-- Pretty-printer for the parsed AST (--emit=ast).
local M = {}

local SKIP = {
  binding = true, info = true, decl = true, decls = true, env = true,
  upvalue = true, line = true, col = true, kind = true, source = true,
}

function M.dump(root)
  local out = {}
  local function rec(node, indent)
    out[#out + 1] = indent .. node.kind
    local keys = {}
    for k, v in pairs(node) do
      if not SKIP[k] then keys[#keys + 1] = k end
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do
      local v = node[k]
      if type(v) ~= "table" then
        out[#out + 1] = indent .. "  " .. k .. " = " .. tostring(v)
      elseif v.kind then
        out[#out + 1] = indent .. "  " .. k .. ":"
        rec(v, indent .. "    ")
      else
        out[#out + 1] = indent .. "  " .. k .. ":"
        for i, item in ipairs(v) do
          if type(item) == "table" and item.kind then
            rec(item, indent .. "    ")
          elseif type(item) == "table" then
            out[#out + 1] = indent .. "    [" .. i .. "] {...}"
          else
            out[#out + 1] = indent .. "    " .. tostring(item)
          end
        end
      end
    end
  end
  rec(root, "")
  return table.concat(out, "\n")
end

return M
