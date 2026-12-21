-- Shared logic of the external corpus harness.
--
-- The runner (corpus/external_runner.lua) and the CI shard script
-- (corpus/ci_run.sh, through a one-line `lua -e`) both consume these rules,
-- and tests/test_corpus.lua drives them with synthetic entries: path
-- resolution, outcome classification and the summary counters are pure
-- functions without I/O, so every regression is testable without cloning
-- anything.

local util = require("luamake.util")

local M = {}

--- The clone directory of one manifest entry.
-- `dir` is either relative to the repository root or absolute (the CI shard
-- script generates absolute paths): an absolute path is used as-is and is
-- never prefixed again by the root.
function M.source_dir(root, entry, default_rel)
  local dir = entry.dir or default_rel
  if util.is_absolute(dir) then return util.normalize(dir) end
  return util.normalize(root .. "/" .. dir)
end

--- Classify one project from the recorded stages.
-- r: { clone_error, checkout_mismatch, copy_error,
--      config, build, luamake } (exit codes, nil when the stage did not run)
-- Returns one of: missing, checkout-mismatch, copy-error,
-- xmake-config-timeout, xmake-config-fail, xmake-timeout, xmake-error,
-- equivalent-build, luamake-timeout, incompatible, divergent, both-fail.
function M.classify(r)
  if r.clone_error or r.missing then return "missing" end
  if r.checkout_mismatch then return "checkout-mismatch" end
  if r.copy_error then return "copy-error" end
  local config, build, lm = r.config, r.build, r.luamake
  if config == 124 then return "xmake-config-timeout" end
  if config ~= nil and config ~= 0 then return "xmake-config-fail" end
  if build == 124 then return "xmake-timeout" end
  if build == nil then return "xmake-error" end
  local xok = build == 0
  if xok and lm == 0 then return "equivalent-build" end
  if xok and lm == 124 then return "luamake-timeout" end
  if xok then return "incompatible" end
  if lm == 0 then return "divergent" end
  return "both-fail"
end

local REAL = {
  ["equivalent-build"] = true, incompatible = true, divergent = true, ["both-fail"] = true,
}
local TIMEOUT = {
  ["xmake-timeout"] = true, ["xmake-config-timeout"] = true, ["luamake-timeout"] = true,
}
local INFRA = { missing = true, ["checkout-mismatch"] = true, ["copy-error"] = true }

--- Counters over classified results.
function M.summarize(results)
  local counts = {}
  for _, r in ipairs(results) do
    counts[r.class] = (counts[r.class] or 0) + 1
  end
  local function total(set)
    local n = 0
    for class in pairs(set) do n = n + (counts[class] or 0) end
    return n
  end
  -- A project built only by luamake (divergent) is NOT Xmake-buildable: the
  -- denominator is "projects the reference Xmake builds here".
  local xmake_buildable = (counts["equivalent-build"] or 0) + (counts.incompatible or 0)
    + (counts["luamake-timeout"] or 0)
  return {
    total = #results,
    xmake_buildable = xmake_buildable,
    luamake_built = (counts["equivalent-build"] or 0) + (counts.divergent or 0),
    equivalent = counts["equivalent-build"] or 0,
    incompatible = counts.incompatible or 0,
    both_fail = counts["both-fail"] or 0,
    divergent = counts.divergent or 0,
    xmake_timeout = (counts["xmake-timeout"] or 0) + (counts["xmake-config-timeout"] or 0),
    luamake_timeout = counts["luamake-timeout"] or 0,
    config_fail = counts["xmake-config-fail"] or 0,
    xmake_error = counts["xmake-error"] or 0,
    missing = counts.missing or 0,
    checkout_mismatch = counts["checkout-mismatch"] or 0,
    copy_error = counts["copy-error"] or 0,
    infrastructure = total(INFRA),
    timeouts = total(TIMEOUT),
    real = total(REAL),
    counts = counts,
  }
end

return M
