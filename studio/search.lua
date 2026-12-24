-- Studio: project-wide plain-text search helpers.
--
-- The dialog streams the file list and scans a few files per timer tick;
-- these pure functions do the per-file matching and the summary so both are
-- unit-tested without a terminal.

local M = {}

M.LIMIT = 300

--- Position of `query` in `line` (plain text), case-insensitive when asked.
function M.find_in_line(line, query, ignore_case)
  if not query or query == "" then return nil end
  if ignore_case then
    return line:lower():find(query:lower(), 1, true)
  end
  return line:find(query, 1, true)
end

--- Match `data` line by line. Returns { { line = n, text = line }, ... },
-- stopping at `limit` matches (the caller aggregates several files).
function M.match_text(data, query, ignore_case, limit)
  limit = limit or M.LIMIT
  if limit <= 0 then return {} end
  local out = {}
  local line_no = 0
  for line in (data .. "\n"):gmatch("(.-)\n") do
    line_no = line_no + 1
    if M.find_in_line(line, query, ignore_case) then
      out[#out + 1] = { line = line_no, text = line }
      if #out >= limit then break end
    end
  end
  return out
end

--- Summary of a finished search; keeps the "matches for" phrase the Studio
-- output panel and its tests read.
function M.summary(query, count, truncated)
  return string.format("%d matches for %q%s", count, tostring(query),
    truncated and " (limit reached)" or "")
end

return M
