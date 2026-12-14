-- Studio Git support: commands and parsing only.
--
-- Everything goes through the real `git` CLI (no library, no embedded
-- implementation): Studio spawns the commands with the shared process engine
-- and this module builds/parses them. Operations are read-only: status,
-- diff, log and show. Nothing here commits, resets, checks out or pushes.

local M = {}

--- Shell-quote one argument (POSIX).
function M.quote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

--- Command line for `git -C dir args`.
function M.command(dir, args)
  return "git -C " .. M.quote(dir) .. " " .. args
end

--- Parse `git status --porcelain=v1 -b`.
-- Returns { branch = "main", ahead = 0, behind = 0, entries = { { code="M",
-- path="src/a.lua", index="M", worktree=" " } ... } }.
function M.parse_status(text)
  local result = { branch = nil, ahead = 0, behind = 0, entries = {} }
  for line in ((text or "") .. "\n"):gmatch("(.-)\n") do
    if line:sub(1, 2) == "##" then
      local rest = line:sub(3):gsub("^%s+", "")
      result.branch = rest:match("^([^%s%.]+)") or rest
      if rest:match("^No commits yet on (.+)$") then result.branch = rest:match("^No commits yet on (.+)$") end
      result.ahead = tonumber(rest:match("ahead (%d+)")) or 0
      result.behind = tonumber(rest:match("behind (%d+)")) or 0
    elseif #line >= 3 then
      local index, worktree = line:sub(1, 1), line:sub(2, 2)
      local path = line:sub(4)
      -- Renames are "old -> new": the new path is the interesting one.
      local arrow = path:find(" -> ", 1, true)
      if arrow then path = path:sub(arrow + 4) end
      local code
      if index == "?" or worktree == "?" then code = "??"
      elseif index == "!" or worktree == "!" then code = "!!"
      elseif index ~= " " then code = index
      else code = worktree end
      result.entries[#result.entries + 1] = {
        path = path, code = code, index = index, worktree = worktree,
      }
    end
  end
  return result
end

--- One-line diff header per file, e.g. " M src/a.lua".
function M.entry_label(entry)
  return string.format("%-2s %s", entry.code, entry.path)
end

--- Line numbers (1-based) of every unified-diff hunk header.
function M.hunk_lines(diff)
  local lines = {}
  local number = 0
  for line in ((diff or "") .. "\n"):gmatch("(.-)\n") do
    number = number + 1
    if line:sub(1, 3) == "@@ " or line:sub(1, 2) == "@@" then lines[#lines + 1] = number end
  end
  return lines
end

--- Next hunk line strictly after `line`, wrapping to the first one.
function M.next_hunk(diff, line, backwards)
  local lines = M.hunk_lines(diff)
  if #lines == 0 then return nil end
  if backwards then
    local previous
    for _, number in ipairs(lines) do
      if number < line then previous = number else break end
    end
    return previous or lines[#lines]
  end
  for _, number in ipairs(lines) do
    if number > line then return number end
  end
  return lines[1]
end

--- Parse `git log --oneline` into { { hash, subject } ... }.
function M.parse_log(text)
  local commits = {}
  for line in ((text or "") .. "\n"):gmatch("(.-)\n") do
    local hash, subject = line:match("^(%x+)%s+(.*)$")
    if hash then commits[#commits + 1] = { hash = hash, subject = subject } end
  end
  return commits
end

return M
