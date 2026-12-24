-- TermLib: Unicode text handling.
--
-- Grapheme cluster segmentation implements the UAX #29 extended grapheme
-- cluster rules (GB3-GB13, including GB9c for Indic conjuncts) on top of the
-- official Unicode 15.1.0 property tables in termlib/unicode_tables.lua,
-- generated from the UCD by tools/gen_unicode.lua.
--
-- Distinct concepts kept apart by this module:
--   * byte offsets        (utf8 module, string indices)
--   * codepoints          (utf8.decode / unicode.property)
--   * grapheme clusters   (unicode.clusters / split / len)
--   * logical edit positions (widgets count clusters)
--   * physical terminal columns (unicode.width / strwidth)
-- A single grapheme can occupy 0, 1 or 2 columns.
--
-- Width policy (per call):
--   { ambiguous = "narrow"|"wide", emoji = "wide"|"narrow" }
-- East Asian Ambiguous characters and emoji presentation follow the policy;
-- the default matches most modern Linux terminals.

local utf8 = require("termlib.utf8")
local tables = require("termlib.unicode_tables")

local M = {}

M.version = tables.version
M.policy = { ambiguous = "narrow", emoji = "wide" }

-- ---------------------------------------------------------------------------
-- properties
-- ---------------------------------------------------------------------------

local prop_cache = {}
local incb_cache = {}

--- Binary search in a flat { first, last, ... } range array.
local function in_ranges(cp, ranges)
  local lo, hi = 1, math.floor(#ranges / 2)
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    local first, last = ranges[mid * 2 - 1], ranges[mid * 2]
    if cp < first then
      hi = mid - 1
    elseif cp > last then
      lo = mid + 1
    else
      return true
    end
  end
  return false
end
M.in_ranges = in_ranges

local classes = tables.grapheme_classes

--- Grapheme break property of a codepoint ("other", "extend", "zwj", ...).
function M.property(cp)
  local cached = prop_cache[cp]
  if cached then return cached end
  local lo, hi = 1, math.floor(#tables.grapheme / 3)
  local prop = "other"
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    local first = tables.grapheme[mid * 3 - 2]
    local last = tables.grapheme[mid * 3 - 1]
    if cp < first then
      hi = mid - 1
    elseif cp > last then
      lo = mid + 1
    else
      prop = classes[tables.grapheme[mid * 3]]
      break
    end
  end
  prop_cache[cp] = prop
  return prop
end

--- Indic_Conjunct_Break property ("consonant", "linker", "extend" or nil).
function M.incb(cp)
  local cached = incb_cache[cp]
  if cached ~= nil then return cached ~= "" and cached or nil end
  local found = ""
  for _, name in ipairs({ "consonant", "linker", "extend" }) do
    if in_ranges(cp, tables.incb[name]) then
      found = name
      break
    end
  end
  incb_cache[cp] = found
  return found ~= "" and found or nil
end

function M.is_extended_pictographic(cp)
  return in_ranges(cp, tables.extpict)
end

-- ---------------------------------------------------------------------------
-- segmentation (UAX #29)
-- ---------------------------------------------------------------------------

local function decode_all(s)
  local cps = {}
  local i = 1
  while i <= #s do
    local cp, next_i = utf8.decode(s, i)
    if not cp then
      cp = s:byte(i)
      next_i = i + 1
    end
    cps[#cps + 1] = { cp = cp, start = i, prop = M.property(cp) }
    i = next_i
  end
  return cps
end

local function should_break_arrays(cps, props, i)
  -- break between cps[i] and cps[i + 1] (parallel arrays, no per-cp tables)
  local ca, cb = cps[i], cps[i + 1]
  local pa, pb = props[i], props[i + 1]
  if pa == "cr" and pb == "lf" then return false end -- GB3
  if pa == "control" or pa == "cr" or pa == "lf" then return true end -- GB4
  if pb == "control" or pb == "cr" or pb == "lf" then return true end -- GB5
  if pa == "l" and (pb == "l" or pb == "v" or pb == "lv" or pb == "lvt") then return false end -- GB6
  if (pa == "lv" or pa == "v") and (pb == "v" or pb == "t") then return false end -- GB7
  if (pa == "lvt" or pa == "t") and pb == "t" then return false end -- GB8
  if pb == "extend" or pb == "zwj" then return false end -- GB9
  if pb == "spacing" then return false end -- GB9a
  if pa == "prepend" then return false end -- GB9b

  -- GB9c: Consonant [Extend Linker]* Linker [Extend Linker]* × Consonant
  if M.incb(cb) == "consonant" then
    local j = i
    local saw_linker = false
    while j >= 1 do
      local incb = M.incb(cps[j])
      if incb == "linker" then
        saw_linker = true
        j = j - 1
      elseif incb == "extend" then
        j = j - 1
      else
        break
      end
    end
    if saw_linker and j >= 1 and M.incb(cps[j]) == "consonant" then
      return false
    end
  end

  if pa == "zwj" and M.is_extended_pictographic(cb) then -- GB11
    local j = i - 1
    while j >= 1 and props[j] == "extend" do j = j - 1 end
    if j >= 1 and M.is_extended_pictographic(cps[j]) then return false end
  end
  if pa == "ri" and pb == "ri" then -- GB12/GB13
    local count, j = 0, i
    while j >= 1 and props[j] == "ri" do
      count = count + 1
      j = j - 1
    end
    if count % 2 == 1 then return false end
  end
  return true -- GB999
end

-- Small bounded cache of cluster arrays for non-ASCII strings. Lists,
-- virtual lists, tables and screen printing split the same row text on every
-- frame; caching the split avoids repeating UTF-8 decoding and UAX #29
-- property lookups. Strings are immutable, so entries never go stale; the
-- cache is cleared wholesale when it grows past the cap and very long text
-- is never cached.
local cluster_cache, cluster_cache_count = {}, 0
local CLUSTER_CACHE_MAX = 512
local CLUSTER_CACHE_BYTES = 2048

local function build_clusters(s)
  local n = #s
  local cps, props, starts = {}, {}, {}
  local count, i = 0, 1
  while i <= n do
    local cp, next_i = utf8.decode(s, i)
    if not cp then
      cp = s:byte(i)
      next_i = i + 1
    end
    count = count + 1
    cps[count] = cp
    props[count] = M.property(cp)
    starts[count] = i
    i = next_i
  end
  local texts, out_starts, ends = {}, {}, {}
  local idx, out_n = 0, 0
  while idx < count do
    local first = idx + 1
    local last = first
    while last < count do
      local pa = props[last]
      local pb = props[last + 1]
      local break_here
      if pa == "cr" and pb == "lf" then
        break_here = false -- GB3
      elseif pa == "control" or pa == "cr" or pa == "lf" then
        break_here = true -- GB4
      elseif pb == "control" or pb == "cr" or pb == "lf" then
        break_here = true -- GB5
      elseif pb == "extend" or pb == "zwj" or pb == "spacing" then
        break_here = false -- GB9/GB9a
      elseif pa == "prepend" then
        break_here = false -- GB9b
      elseif pa == "l" and (pb == "l" or pb == "v" or pb == "lv" or pb == "lvt") then
        break_here = false -- GB6
      elseif (pa == "lv" or pa == "v") and (pb == "v" or pb == "t") then
        break_here = false -- GB7
      elseif (pa == "lvt" or pa == "t") and pb == "t" then
        break_here = false -- GB8
      else
        -- GB999 breaks by default; only GB9c (Indic conjunct), GB11 (emoji
        -- ZWJ) and GB12/13 (regional indicators) can suppress it here.
        if pa == "zwj" or (pa == "ri" and pb == "ri")
          or M.incb(cps[last + 1]) == "consonant" then
          break_here = should_break_arrays(cps, props, last)
        else
          break_here = true
        end
      end
      if break_here then break end
      last = last + 1
    end
    idx = last
    out_n = out_n + 1
    local start_byte = starts[first]
    local end_byte = (starts[last + 1] and starts[last + 1] - 1) or n
    out_starts[out_n] = start_byte
    ends[out_n] = end_byte
    texts[out_n] = s:sub(start_byte, end_byte)
  end
  return { texts = texts, starts = out_starts, ends = ends, n = out_n }
end

--- Iterate grapheme clusters: returns (cluster_string, start_byte, end_byte).
function M.clusters(s)
  s = tostring(s)
  -- Printable ASCII is the overwhelmingly common UI text and every byte is
  -- one cluster: skip the codepoint/table work entirely.
  if not s:find("[%z\1-\31\127-\255]") then
    local i = 0
    local n = #s
    return function()
      if i >= n then return nil end
      local start_byte = i + 1
      i = start_byte
      return s:sub(start_byte, start_byte), start_byte, start_byte
    end
  end
  local entry = cluster_cache[s]
  if not entry then
    entry = build_clusters(s)
    if #s <= CLUSTER_CACHE_BYTES then
      if cluster_cache_count >= CLUSTER_CACHE_MAX then
        cluster_cache, cluster_cache_count = {}, 0
      end
      cluster_cache[s] = entry
      cluster_cache_count = cluster_cache_count + 1
    end
  end
  local i, n = 0, entry.n
  local texts, starts, ends = entry.texts, entry.starts, entry.ends
  return function()
    if i >= n then return nil end
    i = i + 1
    return texts[i], starts[i], ends[i]
  end
end

--- Number of grapheme clusters.
function M.len(s)
  s = tostring(s)
  if not s:find("[%z\1-\31\127-\255]") then return #s end
  local n = 0
  for _ in M.clusters(s) do n = n + 1 end
  return n
end

--- Table of grapheme clusters.
function M.split(s)
  local out = {}
  for cluster in M.clusters(s) do out[#out + 1] = cluster end
  return out
end

-- ---------------------------------------------------------------------------
-- width
-- ---------------------------------------------------------------------------

local function is_emoji_cluster(cps)
  local has_zwj, pict, ri = false, 0, 0
  for _, c in ipairs(cps) do
    if c.cp == 0xFE0E then return false end -- text presentation selector
    if c.cp == 0xFE0F then return true end -- emoji presentation selector
    if c.prop == "zwj" then has_zwj = true end
    if c.prop == "ri" then ri = ri + 1 end
    if M.is_extended_pictographic(c.cp) then pict = pict + 1 end
  end
  if ri >= 2 then return true end
  if has_zwj and pict >= 2 then return true end
  if in_ranges(cps[1].cp, tables.emoji_presentation) then return true end
  return false
end

local width_cache, width_cache_size = {}, 0
local width_default, width_default_size = {}, 0

--- Display width of one grapheme cluster under a width policy.
function M.width(cluster, policy)
  -- Single-byte ASCII: printable is one column, controls are zero. Avoids
  -- building a cache key and decoding UTF-8 for every rendered cell.
  if #cluster == 1 then
    local b = cluster:byte(1)
    if b < 128 then
      if b >= 32 and b < 127 then return 1 end
      return 0
    end
  end
  local ambiguous = policy and policy.ambiguous or "narrow"
  local emoji = policy and policy.emoji or "wide"
  if ambiguous == M.policy.ambiguous and emoji == M.policy.emoji then
    local cached = width_default[cluster]
    if cached then return cached end
    local result = M._width(cluster, M.policy)
    if width_default_size > 8192 then
      width_default, width_default_size = {}, 0
    end
    width_default[cluster] = result
    width_default_size = width_default_size + 1
    return result
  end
  policy = policy or M.policy
  local key = ambiguous .. "/" .. emoji .. "\0" .. cluster
  local cached = width_cache[key]
  if cached then return cached end
  local result = M._width(cluster, policy)
  if width_cache_size > 8192 then
    width_cache, width_cache_size = {}, 0
  end
  width_cache[key] = result
  width_cache_size = width_cache_size + 1
  return result
end

function M._width(cluster, policy)
  local cps = decode_all(cluster)
  if #cps == 0 then return 0 end
  for _, c in ipairs(cps) do
    if c.cp == 0xFE0E then return 1 end -- text presentation selector
  end

  if is_emoji_cluster(cps) then
    return policy.emoji == "narrow" and 1 or 2
  end

  local total = 0
  for _, c in ipairs(cps) do
    local prop = c.prop
    local w
    if prop == "extend" or prop == "zwj" then
      w = 0
    elseif prop == "control" or prop == "cr" or prop == "lf" or c.cp == 0 then
      w = 0
    elseif in_ranges(c.cp, tables.eaw_wide) then
      w = 2
    elseif in_ranges(c.cp, tables.eaw_ambiguous) then
      w = policy.ambiguous == "wide" and 2 or 1
    else
      w = 1
    end
    total = total + w
  end
  if total > 2 then total = 2 end -- a cluster never occupies more than 2 cells
  return total
end

--- Display width of a string, counting whole grapheme clusters.
function M.strwidth(s, policy)
  s = tostring(s)
  if not s:find("[\128-\255]") then
    local total = 0
    for i = 1, #s do
      local b = s:byte(i)
      if b >= 32 and b < 127 then total = total + 1 end
    end
    return total
  end
  local total = 0
  for cluster in M.clusters(s) do
    total = total + M.width(cluster, policy)
  end
  return total
end

--- Truncate to at most maxw columns without splitting a cluster.
-- Returns the truncated string and its width.
function M.truncate(s, maxw, policy)
  s = tostring(s)
  if maxw <= 0 then return "", 0 end
  -- Printable ASCII (labels, code, paths, log lines): one byte is one
  -- column, no cluster iteration or width lookups.
  if not s:find("[%z\1-\31\127-\255]") then
    if #s <= maxw then return s, #s end
    return s:sub(1, maxw), maxw
  end
  local out, total, broke = {}, 0, false
  for cluster in M.clusters(s) do
    local w = M.width(cluster, policy)
    if total + w > maxw then broke = true; break end
    out[#out + 1] = cluster
    total = total + w
  end
  if not broke then return s, total end
  return table.concat(out), total
end

--- Fit into exactly width columns (truncate or pad).
function M.fit(s, width, align, policy)
  align = align or "left"
  local text, w = M.truncate(s, width, policy)
  local pad = math.max(0, width - w)
  if pad == 0 then return text end
  if align == "right" then
    return string.rep(" ", pad) .. text
  elseif align == "center" then
    local left = math.floor(pad / 2)
    return string.rep(" ", left) .. text .. string.rep(" ", pad - left)
  end
  return text .. string.rep(" ", pad)
end

--- Slice by display columns (cluster-safe).
function M.slice(s, startw, maxw, policy)
  s = tostring(s)
  if maxw <= 0 then return "" end
  if not s:find("[%z\1-\31\127-\255]") then
    local start = math.max(0, math.ceil(startw or 0))
    if start >= #s then return "" end
    local stop = math.min(#s, start + maxw)
    return s:sub(start + 1, stop)
  end
  local out, col, total = {}, 0, 0
  for cluster in M.clusters(s) do
    local w = M.width(cluster, policy)
    if col >= startw and total + w <= maxw then
      out[#out + 1] = cluster
      total = total + w
    end
    col = col + w
    if total >= maxw then break end
  end
  return table.concat(out)
end

M.ext_pict = tables.extpict
M.ambiguous = tables.eaw_ambiguous
M.wide = tables.eaw_wide

--- Make terminal control characters visible instead of emitting them.
-- Text widgets render untrusted content (log lines, file names, cells) and
-- must never forward escapes to the terminal; newlines and tabs become
-- visible markers because a widget line is one physical row.
function M.sanitize(text)
  text = tostring(text)
  -- Most UI text (file names, code, ASCII logs) has no control bytes at all;
  -- skip the four gsub passes and return the original string unchanged.
  if not text:find("[%z\1-\31\127]") then return text end
  text = text:gsub("\r\n", "␤"):gsub("[\r\n]", "␤"):gsub("\t", "→")
  return (text:gsub("[%z\1-\8\11\12\14-\31\127]", "·"))
end

return M
