-- Transactional / recoverable install and uninstall for Lua distribution
-- trees (used by tools/dist.lua and testable in isolation).
--
-- POSIX rename is atomic on one filesystem. The prefix houses three private
-- paths during a transaction:
--   .luamake-install.stage      new files copied here while the old tree stays live
--   .luamake-install.rollback   old files/manifest moved aside + journal
--   .luamake-install.lock       advisory prefix lock serializing operations
--
-- Install moves the old manifest and files into rollback, then moves staged
-- files into place, then atomically writes the new manifest. Uninstall moves
-- the manifest and files into rollback, marks the commit, then deletes the
-- rollback tree. A crash at any step is recovered by the next install,
-- uninstall or `recover`:
--   moving_old        -> restore the old tree and manifest
--   placing_new       -> rollback unless the new manifest was committed
--   uninstall_moving  -> restore the old tree and manifest
--   uninstall_committed -> finish deleting the rollback tree
-- Staging failures leave the old tree untouched and only remove the stage.
-- Unmanaged user files are never in the manifests; if one collides with a new
-- install path it is moved aside under rollback/untracked and restored on
-- rollback. No external dependency beyond POSIX tools already required by
-- tools/dist.lua (os.remove, os.rename, mkdir/rmdir/find/rm used by util).

local util = require("luamake.util")
local lock = require("luamake.lock")

local M = {}

M.STAGE = ".luamake-install.stage"
M.ROLLBACK = ".luamake-install.rollback"
M.LOCK = ".luamake-install.lock"

--- A manifest member must be a normalized relative path inside the prefix.
function M.safe_member(rel)
  if type(rel) ~= "string" or rel == "" then return false end
  if rel:find("%z", 1, true) or rel:find("\\", 1, true) then return false end
  if rel:sub(1, 1) == "/" or rel:match("^%a:") then return false end
  if rel:match("/$") or rel:find("//", 1, true) then return false end
  for part in rel:gmatch("[^/]+") do
    if part == ".." or part == "." then return false end
  end
  return util.normalize(rel) == rel
end

local function parse_manifest_text(text, label)
  local entries = {}
  for line in tostring(text or ""):gmatch("[^\n]+") do
    if not M.safe_member(line) then
      error("unsafe manifest entry in " .. label .. ": " .. string.format("%q", line), 0)
    end
    entries[#entries + 1] = line
  end
  return entries
end

--- Read and validate a manifest. Returns entries, or nil when the file is absent.
function M.read_manifest(path, label)
  local text = util.read_file(path)
  if not text then return nil end
  return parse_manifest_text(text, label or path), text
end

local function manifest_text(entries)
  if #entries == 0 then return "" end
  return table.concat(entries, "\n") .. "\n"
end

local function path_exists(path)
  return util.exists(path)
end

local function is_file(path)
  return path_exists(path) and not util.is_dir(path)
end

local function collect_dirs(prefix, path, dirs)
  local dir = util.dirname(path)
  while dir ~= "." and dir ~= prefix do
    dirs[dir] = true
    dir = util.dirname(dir)
  end
end

local function prune_empty_dirs(dirs)
  local sorted = {}
  for dir in pairs(dirs) do sorted[#sorted + 1] = dir end
  table.sort(sorted, function(a, b) return #a > #b end)
  for _, dir in ipairs(sorted) do
    util.exec("rmdir " .. util.shell_quote(dir) .. " 2>/dev/null")
  end
end

local function prune_paths(prefix, entries, manifest_rel)
  local dirs = {}
  for _, rel in ipairs(entries or {}) do
    collect_dirs(prefix, util.join(prefix, rel), dirs)
  end
  local manifest_dir = util.dirname(util.join(prefix, manifest_rel))
  while manifest_dir ~= "." and manifest_dir ~= prefix do
    dirs[manifest_dir] = true
    manifest_dir = util.dirname(manifest_dir)
  end
  prune_empty_dirs(dirs)
end

local function move_aside(prefix, rollback_dir, rel)
  local source = util.join(prefix, rel)
  if not path_exists(source) then return false end
  if util.is_dir(source) then
    error("cannot move directory at manifest path: " .. rel, 0)
  end
  local target = util.join(rollback_dir, "tree/" .. rel)
  util.mkdir_p(util.dirname(target))
  local ok, err = os.rename(source, target)
  if not ok then
    error("cannot move " .. source .. " aside: " .. tostring(err), 0)
  end
  return true
end

-- Restore from a durable rollback copy without consuming it. Recovery can be
-- interrupted after replacing the destination but before removing the journal;
-- keeping the source makes replaying this operation safe. The temporary copy
-- and destination share the prefix filesystem, so the final rename is atomic.
local function restore_file(source, target, rollback_dir, label)
  if path_exists(target) and util.is_dir(target) then
    error("cannot restore over directory: " .. label, 0)
  end
  local temp = util.join(rollback_dir, ".restore.tmp")
  os.remove(temp)
  local copied = util.exec("cp -p " .. util.shell_quote(source) .. " "
    .. util.shell_quote(temp))
  if not copied then error("cannot stage restore " .. label, 0) end
  local ok, err = os.rename(temp, target)
  if not ok then
    os.remove(temp)
    error("cannot restore " .. label .. ": " .. tostring(err), 0)
  end
end

local function restore_old(prefix, rollback_dir, old_entries)
  local count = 0
  for _, rel in ipairs(old_entries or {}) do
    local source = util.join(rollback_dir, "tree/" .. rel)
    if path_exists(source) then
      local target = util.join(prefix, rel)
      util.mkdir_p(util.dirname(target))
      restore_file(source, target, rollback_dir, rel)
      count = count + 1
    end
  end
  return count
end

local function restore_untracked(prefix, rollback_dir)
  local untracked = util.join(rollback_dir, "untracked")
  if not util.is_dir(untracked) then return end
  for _, file in ipairs(util.list_files(untracked)) do
    local rel = util.relative(untracked, file)
    if not M.safe_member(rel) then
      error("unsafe untracked rollback path: " .. tostring(rel), 0)
    end
    local target = util.join(prefix, rel)
    util.mkdir_p(util.dirname(target))
    restore_file(file, target, rollback_dir, "untracked " .. rel)
  end
end

local function remove_new(prefix, stage, rollback_dir, new_entries)
  for _, rel in ipairs(new_entries or {}) do
    -- A staged file is moved away only after its destination has been
    -- processed. If it is still in stage, recovery must leave the destination
    -- alone: it may be an unmanaged file from before the transaction that the
    -- interrupted install had not reached yet.
    local old_copy = util.join(rollback_dir, "tree/" .. rel)
    local untracked_copy = util.join(rollback_dir, "untracked/" .. rel)
    if not path_exists(util.join(stage, rel))
      and not path_exists(old_copy) and not path_exists(untracked_copy) then
      local path = util.join(prefix, rel)
      if path_exists(path) and not util.is_dir(path) then
        os.remove(path)
      end
    end
  end
end

local function restore_manifest(prefix, manifest_rel, rollback_dir, old_text)
  local manifest_path = util.join(prefix, manifest_rel)
  local saved = util.join(rollback_dir, "installed.manifest")
  if path_exists(saved) then
    util.mkdir_p(util.dirname(manifest_path))
    if path_exists(manifest_path) then os.remove(manifest_path) end
    local ok, err = os.rename(saved, manifest_path)
    if not ok then
      error("cannot restore manifest: " .. tostring(err), 0)
    end
  elseif old_text == nil or old_text == "" then
    -- A fresh installation attempted a rollback: no manifest may remain.
    if path_exists(manifest_path) and is_file(manifest_path) then
      os.remove(manifest_path)
    end
  end
end

local function remove_dir(prefix, path)
  if path_exists(path) then
    util.remove_all(path, prefix)
  end
end

local function recover_locked(prefix, manifest_rel, opts)
  local manifest_path = util.join(prefix, manifest_rel)
  local stage = util.join(prefix, M.STAGE)
  local rollback = util.join(prefix, M.ROLLBACK)
  local action = "none"
  if not util.is_dir(rollback) then
    if util.is_dir(stage) then
      remove_dir(prefix, stage)
      action = "removed_stage"
    end
    return action
  end

  local phase = util.trim(util.read_file(util.join(rollback, "phase")) or "")
  local old_text = util.read_file(util.join(rollback, "old.manifest"))
  local new_text = util.read_file(util.join(rollback, "new.manifest"))
  local old_entries = parse_manifest_text(old_text or "", "rollback old manifest")
  local new_entries = parse_manifest_text(new_text or "", "rollback new manifest")
  local current_text = util.read_file(manifest_path)

  if phase == "" then
    -- Crash before the phase was published: no managed files were moved yet.
    action = "discarded_metadata"
  elseif phase == "committed" then
    action = "cleaned_committed"
  elseif phase == "restored" then
    -- Restoration completed before transient-tree cleanup began. A prior
    -- cleanup may have removed some rollback copies, so replay must only
    -- finish deleting remnants and must not inspect the install manifest.
    action = "cleaned_rollback"
  elseif phase == "placing_new" and current_text ~= nil and current_text == (new_text or "") then
    -- Crash after the atomic manifest write, before cleanup.
    prune_paths(prefix, old_entries, manifest_rel)
    action = "cleaned_committed"
  elseif phase == "uninstall_committed" then
    -- Uninstall committed: discard the rollback tree and finish directory pruning.
    if path_exists(manifest_path) and current_text == old_text then
      os.remove(manifest_path)
    end
    prune_paths(prefix, old_entries, manifest_rel)
    action = "completed_uninstall"
  elseif phase == "placing_new" then
    remove_new(prefix, stage, rollback, new_entries)
    restore_untracked(prefix, rollback)
    restore_old(prefix, rollback, old_entries)
    restore_manifest(prefix, manifest_rel, rollback, old_text)
    util.write_file_atomic(util.join(rollback, "phase"), "restored\n")
    action = "rolled_back_placing_new"
  elseif phase == "moving_old" or phase == "uninstall_moving" then
    restore_old(prefix, rollback, old_entries)
    restore_manifest(prefix, manifest_rel, rollback, old_text)
    util.write_file_atomic(util.join(rollback, "phase"), "restored\n")
    action = "rolled_back_" .. phase
  else
    error("unknown install transaction phase in " .. rollback .. ": " .. tostring(phase), 0)
  end
  remove_dir(prefix, rollback)
  remove_dir(prefix, stage)
  return action
end

local function with_lock(prefix, opts, fn)
  local timeout = (opts and opts.lock_timeout) or 30
  local release = lock.acquire_path(util.join(prefix, M.LOCK), { timeout = timeout })
  local ok, a, b = pcall(fn)
  release()
  if not ok then error(a, 0) end
  return a, b
end

local function simulated_crash(point)
  local err = { simulated = true, point = point,
    message = "simulated interruption at " .. tostring(point) }
  error(err, 0)
end

local function fault(opts, point)
  if opts and opts.crash_at == point then simulated_crash(point) end
end

--- Transactional install/upgrade.
-- `manifest_rel` is the manifest path relative to prefix. `build_stage(stage)`
-- copies the new tree into a private stage directory and returns the sorted
-- list of installed relative paths (validated here).
function M.install(prefix, manifest_rel, build_stage, opts)
  opts = opts or {}
  prefix = util.normalize(prefix or "")
  if prefix == "" then error("install needs a prefix", 0) end
  if type(manifest_rel) ~= "string" or not M.safe_member(manifest_rel) then
    error("unsafe manifest path: " .. tostring(manifest_rel), 0)
  end
  return with_lock(prefix, opts, function()
    recover_locked(prefix, manifest_rel, opts)
    local manifest_path = util.join(prefix, manifest_rel)
    local old_entries, old_text = M.read_manifest(manifest_path, "installed manifest")
    old_entries = old_entries or {}
    old_text = old_text or ""

    local stage = util.join(prefix, M.STAGE)
    remove_dir(prefix, stage)
    util.mkdir_p(stage)
    local ok_stage, entries = pcall(build_stage, stage)
    if not ok_stage then
      remove_dir(prefix, stage)
      error(entries, 0)
    end
    if type(entries) ~= "table" then
      remove_dir(prefix, stage)
      error("stage builder returned no entry list", 0)
    end
    local seen = {}
    for _, rel in ipairs(entries) do
      if not M.safe_member(rel) then
        remove_dir(prefix, stage)
        error("unsafe install path: " .. tostring(rel), 0)
      end
      if seen[rel] then
        remove_dir(prefix, stage)
        error("duplicate install path: " .. tostring(rel), 0)
      end
      seen[rel] = true
      if not is_file(util.join(stage, rel)) then
        remove_dir(prefix, stage)
        error("staged file missing: " .. tostring(rel), 0)
      end
    end
    table.sort(entries)
    fault(opts, "stage")

    local new_text = manifest_text(entries)
    local rollback = util.join(prefix, M.ROLLBACK)
    remove_dir(prefix, rollback)
    util.mkdir_p(rollback)
    util.write_file(util.join(rollback, "old.manifest"), old_text)
    util.write_file(util.join(rollback, "new.manifest"), new_text)
    util.write_file_atomic(util.join(rollback, "phase"), "moving_old\n")

    local function rollback_on_error(err)
      local rok, rerr = pcall(recover_locked, prefix, manifest_rel, opts)
      if not rok then
        error("install failed: " .. (type(err) == "table" and err.message or tostring(err))
          .. "; rollback failed: " .. tostring(rerr), 0)
      end
      error(err, 0)
    end

    local ok_tx, tx_err = pcall(function()
      if old_text ~= "" then
        local saved = util.join(rollback, "installed.manifest")
        util.mkdir_p(util.dirname(saved))
        local ok, err = os.rename(manifest_path, saved)
        if not ok then error("cannot move old manifest aside: " .. tostring(err), 0) end
      end
      local crash_limit = (opts.crash_at == "moving_old") and
        math.max(1, math.ceil(#old_entries / 2)) or nil
      for index, rel in ipairs(old_entries) do
        move_aside(prefix, rollback, rel)
        if crash_limit and index >= crash_limit then simulated_crash("moving_old") end
      end
      fault(opts, "moving_old")
      util.write_file_atomic(util.join(rollback, "phase"), "placing_new\n")
      local new_crash = (opts.crash_at == "placing_new") and
        math.max(1, math.ceil(#entries / 2)) or nil
      for index, rel in ipairs(entries) do
        local source = util.join(stage, rel)
        local target = util.join(prefix, rel)
        util.mkdir_p(util.dirname(target))
        if path_exists(target) then
          if util.is_dir(target) then
            error("cannot install over directory: " .. rel, 0)
          end
          local backup = util.join(rollback, "untracked/" .. rel)
          util.mkdir_p(util.dirname(backup))
          local ok, err = os.rename(target, backup)
          if not ok then error("cannot preserve unmanaged " .. rel .. ": " .. tostring(err), 0) end
        end
        local ok, err = os.rename(source, target)
        if not ok then error("cannot install " .. rel .. ": " .. tostring(err), 0) end
        if new_crash and index >= new_crash then simulated_crash("placing_new") end
      end
      fault(opts, "before_manifest")
      util.write_file_atomic(manifest_path, new_text)
      fault(opts, "committed")
    end)
    if not ok_tx then
      if type(tx_err) == "table" and tx_err.simulated then
        error(tx_err, 0) -- leave the journal for the next operation/recover
      end
      rollback_on_error(tx_err)
    end
    -- Committed. Cleanup is best-effort; an interrupted cleanup is finished
    -- by the next recover/install/uninstall because the new manifest matches.
    pcall(remove_dir, prefix, rollback)
    pcall(remove_dir, prefix, stage)
    prune_paths(prefix, old_entries, manifest_rel)
    return #entries
  end)
end

--- Transactional uninstall. Returns the number of removed files.
function M.uninstall(prefix, manifest_rel, opts)
  opts = opts or {}
  prefix = util.normalize(prefix or "")
  if prefix == "" then error("uninstall needs a prefix", 0) end
  if type(manifest_rel) ~= "string" or not M.safe_member(manifest_rel) then
    error("unsafe manifest path: " .. tostring(manifest_rel), 0)
  end
  return with_lock(prefix, opts, function()
    recover_locked(prefix, manifest_rel, opts)
    local manifest_path = util.join(prefix, manifest_rel)
    local old_entries, old_text = M.read_manifest(manifest_path, "installed manifest")
    if not old_entries then error("no installation manifest under " .. prefix, 0) end
    old_text = old_text or ""
    local rollback = util.join(prefix, M.ROLLBACK)
    remove_dir(prefix, rollback)
    util.mkdir_p(rollback)
    util.write_file(util.join(rollback, "old.manifest"), old_text)
    util.write_file(util.join(rollback, "new.manifest"), "")
    util.write_file_atomic(util.join(rollback, "phase"), "uninstall_moving\n")

    local removed = 0
    local function rollback_on_error(err)
      local rok, rerr = pcall(recover_locked, prefix, manifest_rel, opts)
      if not rok then
        error("uninstall failed: " .. (type(err) == "table" and err.message or tostring(err))
          .. "; rollback failed: " .. tostring(rerr), 0)
      end
      error(err, 0)
    end
    local ok_tx, tx_err = pcall(function()
      local saved = util.join(rollback, "installed.manifest")
      util.mkdir_p(util.dirname(saved))
      local ok, err = os.rename(manifest_path, saved)
      if not ok then error("cannot move manifest aside: " .. tostring(err), 0) end
      local crash_limit = (opts.crash_at == "uninstall_moving") and
        math.max(1, math.ceil(#old_entries / 2)) or nil
      local moved = 0
      for index, rel in ipairs(old_entries) do
        if move_aside(prefix, rollback, rel) then moved = moved + 1 end
        if crash_limit and index >= crash_limit then simulated_crash("uninstall_moving") end
      end
      removed = moved
      fault(opts, "uninstall_moving")
      util.write_file_atomic(util.join(rollback, "phase"), "uninstall_committed\n")
      fault(opts, "uninstall_committed")
    end)
    if not ok_tx then
      if type(tx_err) == "table" and tx_err.simulated then
        error(tx_err, 0)
      end
      rollback_on_error(tx_err)
    end
    -- Committed: delete the rollback tree (actually removes the files).
    local rok, rerr = pcall(remove_dir, prefix, rollback)
    if not rok then
      -- The committed transaction is recoverable by the next operation.
      error(rerr, 0)
    end
    remove_dir(prefix, util.join(prefix, M.STAGE))
    prune_paths(prefix, old_entries, manifest_rel)
    return removed
  end)
end

--- Recover an interrupted install/uninstall transaction. Returns an action.
function M.recover(prefix, manifest_rel, opts)
  opts = opts or {}
  prefix = util.normalize(prefix or "")
  if prefix == "" then error("recover needs a prefix", 0) end
  if type(manifest_rel) ~= "string" or not M.safe_member(manifest_rel) then
    error("unsafe manifest path: " .. tostring(manifest_rel), 0)
  end
  return with_lock(prefix, opts, function()
    return recover_locked(prefix, manifest_rel, opts)
  end)
end

return M
