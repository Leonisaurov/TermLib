-- luamake: semantic version parsing, comparison and constraint matching.
-- Supports: exact "1.2.3", "=1.2.3", ">=1.2", "<=2", ">1.0", "<2.0",
-- caret "^1.2.3", tilde "~1.2" / "~>1.2", wildcards "1.2.x", "*" and
-- OR groups with "||".

local M = {}

local function split_list(s, sep)
  local out = {}
  for item in tostring(s):gmatch("[^" .. sep .. "]+") do out[#out + 1] = item end
  return out
end

--- Parse a version string into { major, minor, patch, prerelease } or nil.
function M.parse(v)
  v = tostring(v):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^v", ""):gsub("%+.*$", "")
  local core, pre = v:match("^(.-)%-(.*)$")
  if not core then core, pre = v, nil end
  local major, minor, patch = core:match("^(%d+)%.?(%d*)%.?(%d*)")
  if not major then return nil end
  return {
    major = tonumber(major),
    minor = tonumber(minor ~= "" and minor or 0),
    patch = tonumber(patch ~= "" and patch or 0),
    prerelease = (pre and pre ~= "") and pre or nil,
  }
end

function M.valid(v)
  return M.parse(v) ~= nil
end

local function compare_prerelease(a, b)
  if a == b then return 0 end
  if a == nil then return 1 end -- release > prerelease
  if b == nil then return -1 end
  local a_ids, b_ids = split_list(a, "."), split_list(b, ".")
  for i = 1, math.max(#a_ids, #b_ids) do
    local x, y = a_ids[i], b_ids[i]
    if x == nil then return -1 end
    if y == nil then return 1 end
    local nx, ny = tonumber(x), tonumber(y)
    if nx and ny then
      if nx ~= ny then return nx < ny and -1 or 1 end
    elseif nx then
      return -1
    elseif ny then
      return 1
    elseif x ~= y then
      return x < y and -1 or 1
    end
  end
  return 0
end

--- Compare two versions: -1, 0 or 1.
function M.compare(a, b)
  local pa, pb = M.parse(a), M.parse(b)
  if not pa then error("invalid version: " .. tostring(a), 2) end
  if not pb then error("invalid version: " .. tostring(b), 2) end
  for _, field in ipairs({ "major", "minor", "patch" }) do
    if pa[field] ~= pb[field] then
      return pa[field] < pb[field] and -1 or 1
    end
  end
  return compare_prerelease(pa.prerelease, pb.prerelease)
end

local function satisfies_one(version, part)
  local op, rest = part:match("^([<>=~^]*)(.*)$")
  if rest == "" or rest == "*" then return true end
  -- Versions outside semver (a git branch such as "dev") only match literally:
  -- Xmake accepts them as version tags, so they must never crash the resolver.
  if not M.valid(version) or not M.valid(rest) then
    if op ~= "" and op ~= "=" then return false end
    if rest:match("[xX]") then
      local prefix = rest:gsub("[xX].*$", "")
      return tostring(version):sub(1, #prefix) == prefix
    end
    return tostring(version) == rest
  end
  if op == "^" then
    local base = M.parse(rest)
    if not base then return false end
    local upper = string.format("%d.0.0", base.major + 1)
    return M.compare(version, rest) >= 0 and M.compare(version, upper) < 0
  elseif op == "~" or op == "~>" then
    local base = M.parse(rest)
    if not base then return false end
    local upper = string.format("%d.%d.0", base.major, base.minor + 1)
    return M.compare(version, rest) >= 0 and M.compare(version, upper) < 0
  elseif op == ">=" then
    return M.compare(version, rest) >= 0
  elseif op == "<=" then
    return M.compare(version, rest) <= 0
  elseif op == ">" then
    return M.compare(version, rest) > 0
  elseif op == "<" then
    return M.compare(version, rest) < 0
  elseif op == "=" then
    return M.compare(version, rest) == 0
  else
    if rest:match("[xX]") then
      local prefix = rest:gsub("[xX].*$", "")
      return tostring(version):sub(1, #prefix) == prefix
    end
    local wanted = M.parse(rest)
    local have = M.parse(version)
    if wanted and have and not wanted.prerelease then
      -- Missing components are wildcards, as in Xmake: "5.4" matches any
      -- 5.4.x (add_requires("lua 5.4") must select a 5.4 release).
      local core = rest:gsub("^v", ""):match("^[%d%.]+") or ""
      local components = 1
      for _ in core:gmatch("%.") do components = components + 1 end
      if components <= 1 then return have.major == wanted.major end
      if components == 2 then
        return have.major == wanted.major and have.minor == wanted.minor
      end
    end
    return M.compare(version, rest) == 0
  end
end

--- True when version satisfies a constraint expression.
function M.satisfies(version, constraint)
  constraint = tostring(constraint or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if constraint == "" then return true end
  for group in constraint:gmatch("[^|]+") do
    local ok = true
    for part in group:gmatch("%S+") do
      if not satisfies_one(version, part) then
        ok = false
        break
      end
    end
    if ok then return true end
  end
  return false
end

--- Pick the highest version satisfying the constraint.
function M.max_satisfying(versions, constraint)
  local best
  for _, v in ipairs(versions) do
    if M.valid(v) and M.satisfies(v, constraint) then
      if not best or M.compare(v, best) > 0 then best = v end
    end
  end
  return best
end

return M
