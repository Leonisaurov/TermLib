-- Studio: normalized diagnostics and next/previous navigation.
--
-- Build output gives file:line: message; the language servers give
-- { range, severity, message } per file. Both become one sorted list and a
-- neighbor step so F9 and the next/previous commands agree on the order.

local M = {}

M.SEVERITIES = { "error", "warning", "info", "hint" }

--- One sorted list from build entries and LSP diagnostics (path -> list).
function M.collect(build_entries, lsp_diagnostics)
  local entries = {}
  for _, entry in ipairs(build_entries or {}) do
    entries[#entries + 1] = {
      path = entry.path, line = entry.line, message = entry.message,
    }
  end
  for path, list in pairs(lsp_diagnostics or {}) do
    for _, diag in ipairs(list or {}) do
      local start = diag.range and diag.range.start
      entries[#entries + 1] = {
        path = path,
        line = (start and start.line or 0) + 1,
        message = (M.SEVERITIES[diag.severity or 1] or "error") .. ": " .. tostring(diag.message),
      }
    end
  end
  table.sort(entries, function(a, b)
    if a.path ~= b.path then return a.path < b.path end
    if a.line ~= b.line then return a.line < b.line end
    return tostring(a.message) < tostring(b.message)
  end)
  return entries
end

--- The entry after (direction 1) or before (direction -1) the position
-- (path, line); wraps around. Without a matching position it returns the
-- first (or last) entry; an empty list returns nil.
function M.neighbor(entries, path, line, direction)
  if #entries == 0 then return nil end
  direction = direction or 1
  local index
  for i, entry in ipairs(entries) do
    if entry.path == path and entry.line == line then index = i; break end
  end
  if not index then
    return direction > 0 and entries[1] or entries[#entries]
  end
  local next_index = index + direction
  if next_index < 1 then next_index = #entries end
  if next_index > #entries then next_index = 1 end
  return entries[next_index]
end

--- Position of an entry (by value) in the list, or nil.
function M.index_of(entries, target)
  for index, entry in ipairs(entries or {}) do
    if entry.path == target.path and entry.line == target.line
      and entry.message == target.message then
      return index
    end
  end
  return nil
end

--- One-line label for the dialog list.
function M.label(entry)
  return string.format("%s:%d  %s", entry.path, entry.line, entry.message)
end

return M
