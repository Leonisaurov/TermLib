-- Focused Q11 ABI/identity check for the integrated DYNABI 6 product.
--
-- Reads the materialized product tree only (no compilation) and verifies that
-- the emitted ABI, the C runtime ABI, the Interop SDK integration reference,
-- and the runtime/header content signatures all agree and match the pin.
--
-- usage: lua5.4 quality/scripts/q11_abi.lua --root=DIR --expect-abi=...
--          --expect-runtime=SIG --expect-header=SIG --json=PATH --md=PATH

local opts = {}
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-root=") then opts.root = a:sub(8)
  elseif a:match("^%-%-expect%-abi=") then opts.expect_abi = a:sub(14)
  elseif a:match("^%-%-expect%-runtime=") then opts.expect_runtime = a:sub(18)
  elseif a:match("^%-%-expect%-header=") then opts.expect_header = a:sub(17)
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
assert(opts.root, "--root is required")
assert(opts.expect_abi, "--expect-abi is required")
assert(opts.expect_runtime, "--expect-runtime is required")
assert(opts.expect_header, "--expect-header is required")

local function read(path)
  local f = assert(io.open(path, "rb"), "cannot read " .. path)
  local data = f:read("*a")
  f:close()
  return data
end
local function find_line(path, pattern)
  local text = read(path)
  local line_no = 0
  for line in text:gmatch("[^\n]+") do
    line_no = line_no + 1
    local captured = line:match(pattern)
    if captured then return captured, line_no, line end
  end
  return nil, nil, nil
end

local emit_path = opts.root .. "/compiler/src/luanc/backend/c/emit.lua"
local runtime_c = opts.root .. "/compiler/src/luanc/backend/c/runtime/luanc_rt.c"
local runtime_dir = opts.root .. "/compiler/src/luanc/backend/c/runtime"
local lnc_h = opts.root .. "/compiler/interop/include/luanc/lnc.h"
local love_aot = opts.root .. "/compiler/interop/tools/love_aot.lua"
local cli_lua = opts.root .. "/compiler/src/luanc/cli.lua"

local emit_abi, emit_line = find_line(emit_path, 'M%.DYNABI%s*=%s*"([^"]+)"')
local c_abi, c_line = find_line(runtime_c, '#define%s+LNC_DYNABI%s+"([^"]+)"')
local sdk_abi, sdk_line = find_line(lnc_h, '#define%s+LNC_ABI_VERSION%s+(%d+)')

local package_src = opts.root .. "/compiler/src/?.lua;" .. opts.root .. "/compiler/src/?/init.lua;"
package.path = package_src .. package.path
local signature = require("luanc.backend.c.signature")
local runtime_sig = signature.runtime(runtime_dir, signature.SOURCES)
local header_sig = signature.header(runtime_dir)

local checks = {}
local function check(name, ok, detail)
  checks[#checks + 1] = { name = name, ok = ok == true, detail = detail or "" }
end
check("emit.lua declares the expected ABI", emit_abi == opts.expect_abi,
  string.format("line %s: %s", tostring(emit_line), tostring(emit_abi)))
check("luanc_rt.c declares the expected ABI", c_abi == opts.expect_abi,
  string.format("line %s: %s", tostring(c_line), tostring(c_abi)))
check("emit and runtime ABI strings agree", emit_abi == c_abi,
  tostring(emit_abi) .. " vs " .. tostring(c_abi))
check("integrated runtime signature matches the pin", runtime_sig == opts.expect_runtime,
  runtime_sig .. " expected " .. opts.expect_runtime)
check("integrated header signature matches the pin", header_sig == opts.expect_header,
  header_sig .. " expected " .. opts.expect_header)
check("integrated tree differs from standalone LuaNC 9ba5959 signatures",
  runtime_sig ~= "f68ff7301de03aae" and header_sig ~= "b9d2b8cb53836bab",
  "integrated " .. runtime_sig .. "/" .. header_sig)
local aot_text = read(love_aot)
check("Interop AOT registry uses the compiler DYNABI contract",
  aot_text:find("emit.DYNABI", 1, true) ~= nil, "love_aot.lua references emit.DYNABI")
local cli_text = read(cli_lua)
check("LuaNC CLI version path prints the same ABI contract",
  cli_text:find('emit").DYNABI', 1, true) ~= nil or cli_text:find("emit.DYNABI", 1, true) ~= nil,
  "cli.lua references emit.DYNABI")
check("Interop SDK declares a stable ABI version", sdk_abi ~= nil,
  "LNC_ABI_VERSION=" .. tostring(sdk_abi) .. " at line " .. tostring(sdk_line))

local failures = 0
for _, c in ipairs(checks) do if not c.ok then failures = failures + 1 end end

local function jstr(s)
  return '"' .. tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end
if opts.json then
  local f = assert(io.open(opts.json, "wb"))
  f:write("{\n")
  f:write("  \"root\": " .. jstr(opts.root) .. ",\n")
  f:write("  \"expected_abi\": " .. jstr(opts.expect_abi) .. ",\n")
  f:write("  \"emit_abi\": " .. jstr(emit_abi or "") .. ",\n")
  f:write("  \"emit_line\": " .. tostring(emit_line or "null") .. ",\n")
  f:write("  \"runtime_c_abi\": " .. jstr(c_abi or "") .. ",\n")
  f:write("  \"runtime_c_line\": " .. tostring(c_line or "null") .. ",\n")
  f:write("  \"runtime_sig\": " .. jstr(runtime_sig) .. ",\n")
  f:write("  \"header_sig\": " .. jstr(header_sig) .. ",\n")
  f:write("  \"expected_runtime_sig\": " .. jstr(opts.expect_runtime) .. ",\n")
  f:write("  \"expected_header_sig\": " .. jstr(opts.expect_header) .. ",\n")
  f:write("  \"sdk_abi_version\": " .. jstr(sdk_abi or "") .. ",\n")
  f:write("  \"checks\": [\n")
  for i, c in ipairs(checks) do
    f:write(string.format("    {\"name\": %s, \"ok\": %s, \"detail\": %s}%s\n",
      jstr(c.name), c.ok and "true" or "false", jstr(c.detail), i < #checks and "," or ""))
  end
  f:write("  ],\n  \"failures\": " .. failures .. "\n}\n")
  f:close()
end
if opts.md then
  local f = assert(io.open(opts.md, "wb"))
  f:write("# Q11 ABI contract check\n\n")
  f:write("- Product root: `" .. opts.root .. "`\n")
  f:write("- DYNABI: `" .. tostring(emit_abi) .. "` (emit line " .. tostring(emit_line)
    .. ", runtime line " .. tostring(c_line) .. ")\n")
  f:write("- Integrated runtime signature: `" .. runtime_sig .. "`\n")
  f:write("- Integrated header signature: `" .. header_sig .. "`\n")
  f:write("- Interop SDK ABI version: `" .. tostring(sdk_abi) .. "`\n\n")
  f:write("| Check | Result | Detail |\n| --- | --- | --- |\n")
  for _, c in ipairs(checks) do
    f:write(string.format("| %s | %s | %s |\n", c.name, c.ok and "PASS" or "FAIL",
      c.detail:gsub("|", "\\|")))
  end
  f:write("\nResult: **" .. (failures == 0 and "PASS" or (failures .. " FAIL")) .. "**\n")
  f:close()
end
for _, c in ipairs(checks) do
  print(string.format("%s %s%s", c.ok and "PASS" or "FAIL", c.name,
    c.detail ~= "" and (" — " .. c.detail) or ""))
end
print("DYNABI=" .. tostring(emit_abi) .. " runtime_sig=" .. runtime_sig .. " header_sig=" .. header_sig)
os.exit(failures == 0 and 0 or 1)
