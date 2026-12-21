-- Consolidate external-corpus result files from different campaigns.
--
-- Every entry is identified by repository name plus the commit that was
-- checked out. The same repository at a different commit is a different
-- measurement and is kept apart; identical (name, commit) pairs are recorded
-- once, with every campaign that saw them listed in `campaigns`.
--
-- Conditions are not assumed to be equal across campaigns: each campaign is
-- tagged with the Xmake reference it used and whether it ran on the
-- development host or in CI, and the report prints the provenance of every
-- deduplicated project so denominators are never added blindly.
--
-- Usage:
--   lua tools/corpus_consolidate.lua FILE_OR_DIR [...]
--
-- A FILE_OR_DIR may be a results .lua file (`return { {name=...}, ... }`), a
-- probe .tsv (`repo<TAB>commit<TAB>OUTCOME`), or a directory that is searched
-- recursively for both. Prints a markdown report; writes nothing.

local TAG = "[corpus-consolidate] "

local function die(msg)
  io.stderr:write(TAG .. msg .. "\n")
  os.exit(1)
end

local function list_files(path)
  local found = {}
  local p = io.popen("find '" .. path:gsub("'", "'\\''") .. "' -type f \\( -name '*.lua' -o -name '*.tsv' \\) 2>/dev/null")
  if p then
    for line in p:lines() do
      if line:match("%.lua$") or line:match("%.tsv$") then
        found[#found + 1] = line
      end
    end
    p:close()
  end
  table.sort(found)
  return found
end

local function load_lua_results(file)
  local chunk = assert(loadfile(file))
  local ok, data = pcall(chunk)
  if not ok or type(data) ~= "table" then
    return nil
  end
  return data
end

local function load_tsv_results(file)
  local rows = {}
  for line in io.lines(file) do
    local name, commit, outcome = line:match("^([^\t]+)\t([^\t]+)\t([^\t]+)")
    if name then
      local class = "probe"
      if outcome:match("^BUILD%-FAIL") then
        class = "xmake-build-fail"
      elseif outcome:match("^BUILD%-OK") or outcome:match("^OK") then
        class = "xmake-build-ok"
      elseif outcome:match("^CONFIG%-FAIL") then
        class = "xmake-config-fail"
      end
      rows[#rows + 1] = { name = name:gsub("[/.]", "_"), repo = name, commit = commit, class = class, note = outcome }
    end
  end
  return rows
end

-- Campaign metadata. Conditions differ between campaigns, so each one keeps
-- its own label; they are never pooled into a single denominator. `prio`
-- orders evidence from oldest to newest so a merge always keeps the latest
-- measurement as the current class.
local function campaign_for(file)
  local ci = file:match("g9%-corpus%-50599035585")
  if ci then
    return {
      id = "g9-ci-50599035585",
      where = "CI (GitHub Actions, ubuntu-latest)",
      xmake = "reference Xmake from the workflow",
      prio = 4,
    }
  end
  if file:match("results%-g8%-14") then
    return { id = "g8-external-14", where = "host", xmake = "Xmake 3.1.3", prio = 2 }
  end
  if file:match("g5/results") then
    return { id = "g5-external-14", where = "host", xmake = "Xmake 3.1.3", prio = 1 }
  end
  if file:match("probe8") then
    return { id = "g8-probe8", where = "host", xmake = "Xmake 3.1.3", prio = 3 }
  end
  if file:match("results%.lua$") then
    return { id = "self-authored", where = "host", xmake = "Xmake 3.1.3", prio = 1 }
  end
  return { id = file, where = "unknown", xmake = "unknown", prio = 0 }
end

local inputs = {}
for i = 1, #arg do
  local path = arg[i]
  local probe = io.open(path, "r")
  if not probe then
    die("no such file or directory: " .. path)
  end
  probe:close()
  -- A directory expands recursively; a file is taken as given.
  local ok, entries = pcall(function()
    local p = io.popen("test -d '" .. path:gsub("'", "'\\''") .. "' && echo dir")
    local out = p and p:read("*l")
    if p then p:close() end
    return out == "dir"
  end)
  if ok and entries then
    for _, f in ipairs(list_files(path)) do
      inputs[#inputs + 1] = f
    end
  else
    inputs[#inputs + 1] = path
  end
end

if #inputs == 0 then
  die("usage: lua tools/corpus_consolidate.lua FILE_OR_DIR [...]")
end

local by_key = {}
local order = {}
local campaigns = {}
for _, file in ipairs(inputs) do
  local campaign = campaign_for(file)
  campaigns[campaign.id] = campaign
  local rows
  if file:match("%.tsv$") then
    rows = load_tsv_results(file)
  else
    rows = load_lua_results(file)
  end
  if not rows then
    io.stderr:write(TAG .. "skipped (not a results file): " .. file .. "\n")
  else
    for _, row in ipairs(rows) do
      if row.name and row.class then
        local commit = row.commit or "?"
        local key = row.name .. "@" .. commit
        local rec = by_key[key]
        if not rec then
          rec = {
            name = row.name,
            commit = commit,
            class = row.class,
            note = row.note or "",
            campaigns = {},
          }
          by_key[key] = rec
          order[#order + 1] = key
        end
        -- Newer evidence wins for the class, but the old one is kept as
        -- history together with the campaign that measured it.
        if campaign.prio > (rec.prio or 0) then
          if rec.class ~= row.class then
            rec.history = (rec.history or "") .. (rec.history ~= "" and ", " or "")
              .. string.format("%s:%s (superseded by %s)", rec.last_campaign or "?", rec.class, campaign.id)
            rec.class = row.class
            rec.note = row.note or ""
          end
          rec.prio = campaign.prio
        elseif rec.class ~= row.class then
          rec.history = (rec.history or "") .. (rec.history ~= "" and ", " or "")
            .. string.format("%s:%s (older than %s)", campaign.id, row.class, rec.last_campaign or "?")
        end
        rec.last_campaign = campaign.id
        rec.campaigns[#rec.campaigns + 1] = campaign.id
      end
    end
  end
end

local function campaign_list(rec)
  local seen, out = {}, {}
  for _, c in ipairs(rec.campaigns) do
    if not seen[c] then
      seen[c] = true
      out[#out + 1] = c
    end
  end
  return table.concat(out, ", ")
end

local counts = {}
for _, key in ipairs(order) do
  local rec = by_key[key]
  counts[rec.class] = (counts[rec.class] or 0) + 1
end

print("# Consolidated external corpus")
print()
print("Deduplicated by repository name + checked-out commit. Each campaign keeps")
print("its own conditions; no denominator is pooled across campaigns.")
print()
print("## Campaigns")
print()
print("| Campaign | Where | Xmake |")
print("| --- | --- | --- |")
for _, id in ipairs((function()
  local ids = {}
  for k in pairs(campaigns) do ids[#ids + 1] = k end
  table.sort(ids)
  return ids
end)()) do
  local c = campaigns[id]
  print(string.format("| %s | %s | %s |", c.id, c.where, c.xmake))
end
print()
print("## Unique (repository, commit) outcomes")
print()
print("| Class | Count |")
print("| --- | ---: |")
local classes = {}
for c in pairs(counts) do classes[#classes + 1] = c end
table.sort(classes)
for _, c in ipairs(classes) do
  print(string.format("| %s | %d |", c, counts[c]))
end
print(string.format("| **total unique** | **%d** |", #order))
print()
print("## Projects seen by more than one campaign")
print()
print("| Project | Commit | Class | Campaigns |")
print("| --- | --- | --- | --- |")
for _, key in ipairs(order) do
  local rec = by_key[key]
  local list = campaign_list(rec)
  if list:find(", ") then
    print(string.format("| %s | %s | %s | %s |", rec.name, rec.commit:sub(1, 12), rec.class, list))
  end
end
print()
print("## Per-project detail")
print()
print("| Project | Commit | Class | Campaigns | Note |")
print("| --- | --- | --- | --- | --- |")
for _, key in ipairs(order) do
  local rec = by_key[key]
  local note = (rec.note or ""):gsub("|", "\\|"):gsub("\n", " ")
  if rec.history then
    note = note .. " [history: " .. rec.history:gsub("|", "\\|") .. "]"
  end
  if #note > 90 then note = note:sub(1, 87) .. "..." end
  print(string.format("| %s | %s | %s | %s | %s |", rec.name, rec.commit:sub(1, 12), rec.class, campaign_list(rec), note))
end
