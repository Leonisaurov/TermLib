-- Studio unsaved-buffer recovery.
--
-- Modified buffers are written to a draft store (one file per project, next
-- to the session settings) on a timer and on exit, so a crash or a killed
-- terminal never loses them. On the next start a buffer whose draft differs
-- from the file on disk is recovered in memory as modified: nothing is
-- written to the user's file without an explicit save.
--
-- The store is plain data, read with the same hostile-input rules as the
-- settings (no code execution, unknown shapes ignored).

local util = require("termlib.util")
local settings = require("studio.settings")

local M = {}

function M.path(project_dir)
  local explicit = os.getenv("STUDIO_DRAFTS")
  if explicit and explicit ~= "" then return explicit end
  return util.join(project_dir or ".", ".luamake/studio-drafts.lua")
end

--- path -> draft text; an unreadable or corrupted store is empty.
function M.load(path)
  local value = settings.read_data(path)
  local drafts = {}
  if type(value) == "table" then
    for file, text in pairs(value) do
      if type(file) == "string" and type(text) == "string" then drafts[file] = text end
    end
  end
  return drafts
end

function M.save(drafts, path)
  local clean = {}
  for file, text in pairs(drafts or {}) do
    if type(file) == "string" and type(text) == "string" then clean[file] = text end
  end
  if next(clean) == nil then
    -- No draft left: remove the store instead of keeping an empty file.
    os.remove(path)
    return path
  end
  return settings.save(clean, path, "TermLib Studio drafts")
end

--- The text to load for a file: its draft when it differs from disk, else
-- nil (the caller keeps the disk contents).
function M.recovered(drafts, file, disk_text)
  local draft = drafts and drafts[file]
  if draft and draft ~= disk_text then return draft end
  return nil
end

return M
