-- Provenance record of a campaign: which commits, platform, configuration and
-- tool versions produced the reports in this run. Written before the tests,
-- so a failed campaign still says exactly what it was testing.
--
-- usage: lua5.4 quality/scripts/provenance.lua [--json=PATH] [--md=PATH]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")

local opts = {}
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6) end
end
opts.json = opts.json or (lab.quality .. "/reports/provenance.json")
opts.md = opts.md or (lab.quality .. "/reports/provenance.md")

local function capture(cmd)
  local rc, out = lab.exec(cmd, { cwd = lab.scratch or lab.quality })
  if rc ~= 0 then return nil end
  return (out:gsub("%s+$", ""))
end

local function env(name)
  local v = os.getenv(name)
  if v == nil or v == "" then return nil end
  return v
end

local info = {
  lab = {
    commit = env("GITHUB_SHA") or lab.ref_of(lab.repo),
    ref = env("GITHUB_REF_NAME") or capture("git -C " .. lab.shquote(lab.repo) .. " rev-parse --abbrev-ref HEAD"),
    workflow = env("GITHUB_WORKFLOW"),
    run = env("GITHUB_RUN_ID"),
    profile = env("QUALITY_PROFILE") or "-",
  },
  product = { root = lab.product, commit = lab.ref_of(lab.product) },
  luanc = { root = lab.luanc, commit = lab.ref_of(lab.luanc) },
  interop = env("INTEROP_ROOT") and { root = env("INTEROP_ROOT"), commit = lab.ref_of(env("INTEROP_ROOT")) } or nil,
  platform = {
    os = capture("uname -srmo") or "unknown",
    cpu = (capture("grep -m1 'model name' /proc/cpuinfo") or ""):match("model name%s*:%s*(.+)") or "unknown",
    cores = capture("nproc"),
  },
  tools = {
    lua = capture(lab.reference .. " -v 2>&1"),
    host_lua = capture(lab.host_lua .. " -v 2>&1"),
    gcc = capture("gcc --version 2>/dev/null | head -1"),
    clang = capture("clang --version 2>/dev/null | head -1"),
    luajit = capture("luajit -v 2>&1"),
    xmake = capture("xmake --version 2>&1 | head -1"),
    python = capture("python3 --version 2>&1"),
  },
  configuration = {
    levels = env("QUALITY_LEVELS") or "0,1,2",
    gcstress = env("QUALITY_GCSTRESS") or "50",
    fuzz_seed = env("FUZZ_SEED"),
    fuzz_count = env("FUZZ_COUNT"),
    official_all = env("QUALITY_OFFICIAL_ALL"),
  },
  campaign = {
    pin_file = env("QUALITY_PIN_FILE") or "none (exploratory: follows the branch tips)",
    pin_hash = env("QUALITY_PIN_HASH"),
    official_modes = env("QUALITY_OFFICIAL_MODES") or "strict",
  },
}

lab.writefile(opts.json, json.encode(info) .. "\n")

local md = { "# Campaign provenance", "",
  "| Item | Value |", "| --- | --- |" }
local rows = {
  { "Lab commit", info.lab.commit }, { "Lab ref", info.lab.ref },
  { "Workflow / run", (info.lab.workflow or "?") .. " / " .. (info.lab.run or "?") },
  { "Profile", info.lab.profile }, { "TermLib commit", info.product.commit },
  { "LuaNC commit", info.luanc.commit },
  { "Interop commit", info.interop and info.interop.commit or "not requested" },
  { "Platform", info.platform.os }, { "CPU / cores", info.platform.cpu .. " / " .. tostring(info.platform.cores) },
  { "Lua (oracle)", info.tools.lua }, { "Host Lua", info.tools.host_lua },
  { "gcc", info.tools.gcc }, { "clang", info.tools.clang }, { "LuaJIT", info.tools.luajit },
  { "Xmake", info.tools.xmake }, { "Python", info.tools.python },
  { "Levels / GC stress", info.configuration.levels .. " / " .. info.configuration.gcstress },
  { "Fuzz seed / count", (info.configuration.fuzz_seed or "-") .. " / " .. (info.configuration.fuzz_count or "-") },
  { "Official full run", info.configuration.official_all or "no" },
  { "Official modes", info.campaign.official_modes },
  { "Campaign pin", info.campaign.pin_file ..
      (info.campaign.pin_hash and (" (sha256 " .. info.campaign.pin_hash:sub(1, 12) .. ")") or "") },
}
for _, row in ipairs(rows) do
  md[#md + 1] = string.format("| %s | %s |", row[1], tostring(row[2]):gsub("|", "\\|"))
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")
print(table.concat(md, "\n"))
