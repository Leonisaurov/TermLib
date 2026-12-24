-- Static unit-test inventory reconciliation for the standalone compiler tree.
-- Counts every H.test registration in compiler/tests/test_*.lua, matches the
-- runner's discovery rule, and records test names/file counts as evidence.
-- usage: lua5.4 quality/compiler/test_inventory.lua --root=DIR --expect=98
--          --json=PATH --md=PATH
local opts = {}
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-root=") then opts.root = a:sub(8)
  elseif a:match("^%-%-expect=(%d+)") then opts.expect = tonumber(a:sub(10))
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
assert(opts.root, "--root required")
opts.json = opts.json or "test-inventory.json"
opts.md = opts.md or "test-inventory.md"
local dir = opts.root:gsub("/+$", "") .. "/compiler/tests"
local files = {}
local p = io.popen("ls " .. string.format("%q", dir) .. "/test_*.lua 2>/dev/null")
for line in (p and p:read("*a") or ""):gmatch("[^\n]+") do files[#files + 1] = line end
if p then p:close() end
table.sort(files)

local tests, file_counts, skip_markers = {}, {}, {}
for _, path in ipairs(files) do
  local f = assert(io.open(path, "rb")); local data = f:read("*a"); f:close()
  local base = path:match("([^/\\]+)$")
  local count = 0
  for line in data:gmatch("[^\n]+") do
    local name = line:match('H%.test%s*%(%s*"([^"]+)"') or line:match("H%.test%s*%(%s*'([^']+)'")
    if name then
      count = count + 1
      tests[#tests + 1] = { file = base, name = name }
    end
    if line:match("H%.skip%s*%(") or line:match("H%.pending%s*%(") or line:match("skipped%s*=") then
      skip_markers[#skip_markers + 1] = base .. ": " .. line:gsub("^%s+", "")
    end
  end
  file_counts[#file_counts + 1] = { file = base, tests = count }
end
local total = #tests
local pass = (opts.expect == nil) or (total == opts.expect)
local function esc(s) return (s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", " ")) end
local parts, names = {}, {}
for _, fc in ipairs(file_counts) do
  parts[#parts + 1] = string.format('{"file":"%s","tests":%d}', esc(fc.file), fc.tests)
end
for _, t in ipairs(tests) do
  names[#names + 1] = string.format('{"file":"%s","name":"%s"}', esc(t.file), esc(t.name))
end
local sf = assert(io.open(opts.json, "wb"))
sf:write(string.format('{"root":"%s","files":%d,"tests":%d,"expected":%s,"count_ok":%s,"file_counts":[%s],"tests":[%s],"skip_markers":%d}\n',
  esc(opts.root), #files, total, tostring(opts.expect or "null"), tostring(pass),
  table.concat(parts, ","), table.concat(names, ","), #skip_markers))
sf:close()
local md = { "# Q12 unit-test inventory reconciliation", "",
  string.format("- Root: `%s`", opts.root),
  string.format("- Runner discovery (`test_*.lua` files): **%d files**", #files),
  string.format("- `H.test` registrations: **%d** (expected `%s`): **%s**", total,
    tostring(opts.expect or "-"), pass and "PASS" or "FAIL"),
  string.format("- Skip/pending markers in test files: **%d**", #skip_markers), "",
  "| File | Tests |", "| --- | ---: |" }
for _, fc in ipairs(file_counts) do md[#md + 1] = string.format("| `%s` | %d |", fc.file, fc.tests) end
if #skip_markers > 0 then
  md[#md + 1] = ""; md[#md + 1] = "Skip/pending markers:"; md[#md + 1] = ""
  for _, s in ipairs(skip_markers) do md[#md + 1] = "- " .. s end
end
local mf = assert(io.open(opts.md, "wb")); mf:write(table.concat(md, "\n") .. "\n"); mf:close()
print(string.format("%d test files, %d H.test registrations (expected %s): %s; skip markers=%d",
  #files, total, tostring(opts.expect or "-"), pass and "PASS" or "FAIL", #skip_markers))
os.exit(pass and 0 or 1)
