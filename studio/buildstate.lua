-- Studio: build progress and completion labels.
--
-- Pure formatting so the states are unit-tested: a build is running, being
-- cancelled, or finished (ok / failed / cancelled). A cancelled job is never
-- reported as a finished success, whatever exit status the killed process
-- produced.

local M = {}

--- Number of lines in a text (an empty text has none; a final newline does
-- not start an extra line).
function M.count_lines(text)
  if not text or text == "" then return 0 end
  local count, last = 0, 1
  while true do
    local index = text:find("\n", last, true)
    if not index then break end
    count = count + 1
    last = index + 1
  end
  if last <= #text then count = count + 1 end
  return count
end

--- Box title while a job runs (or is waiting for its termination).
function M.running_title(task, elapsed, lines, cancelled)
  if cancelled then
    return string.format(" Output - luamake %s (cancelling...) ", tostring(task))
  end
  return string.format(" Output - luamake %s (running %ds, %d lines, F8 cancels) ",
    tostring(task), math.max(0, elapsed or 0), lines or 0)
end

--- Title and output footer when a job ends. Returns title, footer, status
-- ("ok", "failed" or "cancelled").
function M.finished(task, code, cancelled, elapsed, lines)
  task = tostring(task)
  elapsed = math.max(0, elapsed or 0)
  lines = lines or 0
  if cancelled then
    return string.format(" Output - luamake %s (cancelled) ", task),
      string.format("\n[luamake %s cancelled after %ds]", task, elapsed),
      "cancelled"
  end
  local status = code == 0 and "ok" or "failed"
  return string.format(" Output - luamake %s (exit %s) ", task, tostring(code)),
    string.format("\n[luamake %s finished with exit code %s in %ds, %d lines]",
      task, tostring(code), elapsed, lines),
    status
end

return M
