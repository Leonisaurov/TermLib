-- Differential fuzzing: seeded valid programs vs PUC Lua 5.4, and invalid
-- inputs against the frontend. See quality/README.md for the profiles.
--
-- usage: lua5.4 quality/fuzz/run.lua [--mode=valid|invalid] [--seed=N]
--          [--count=M] [--levels=0,1,2] [--gcstress=N] [--reduce] [--save]
--          [--json=PATH] [--md=PATH]
-- A failing program is kept (and optionally reduced and saved as a
-- regression) with its seed, level and command.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. here .. "/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")
local gen = require("generate")
local reducer = require("reduce")

local opts = { mode = "valid", seed = 1, count = 10, levels = { 0, 1, 2 }, gcstress = 0,
  reduce = false, save = false }
for _, a in ipairs(arg or {}) do
  local mode = a:match("^%-%-mode=(%a+)$")
  local seed = a:match("^%-%-seed=(%d+)$")
  local count = a:match("^%-%-count=(%d+)$")
  local levels = a:match("^%-%-levels=(.+)$")
  local gs = a:match("^%-%-gcstress=(%d+)$")
  if mode then opts.mode = mode
  elseif seed then opts.seed = tonumber(seed)
  elseif count then opts.count = tonumber(count)
  elseif levels then
    opts.levels = {}
    for n in levels:gmatch("%d+") do opts.levels[#opts.levels + 1] = tonumber(n) end
  elseif gs then opts.gcstress = tonumber(gs)
  elseif a == "--reduce" then opts.reduce = true
  elseif a == "--save" then opts.save = true
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/fuzz-" .. opts.mode .. "-" .. opts.seed .. ".json")
opts.md = opts.md or (lab.quality .. "/reports/fuzz-" .. opts.mode .. "-" .. opts.seed .. ".md")
lab.mkdirp(lab.quality .. "/reports")

local work = lab.workdir("fuzz-" .. opts.mode)
lab.scratch = work
lab.mkdirp(work .. "/build")
local failures = {}
local results = {}

local NONFATAL = { OK = true, ACCEPTED = true, CLEAN_REJECT = true, DIAG_FORMAT = true }

local function record(entry)
  results[#results + 1] = entry
  if not NONFATAL[entry.status] then
    failures[#failures + 1] = entry
    print(string.format("FAIL seed=%d %s %s", entry.seed, entry.status, entry.detail or ""))
  elseif entry.status == "DIAG_FORMAT" then
    print(string.format("note seed=%d DIAG_FORMAT %s", entry.seed, entry.detail or ""))
  end
end

if opts.mode == "valid" then
  -- Identity of a failure: the coarse status alone is not enough, or the
  -- reducer "preserves" a compile error by turning it into a syntax error.
  local function diag_signature(text)
    local line = (text or ""):match("luanc: [^\n]*") or text or ""
    line = line:gsub("^luanc: ", "")
    line = line:gsub("^@?[^%s]-%.lua:%d*:?%d*:? ", "")
    local stage, msg = line:match("^(%a+): (.*)$")
    return (stage or "?") .. ": " .. (msg or "?")
  end
  local function signature(status, detail)
    if status == "COMPILE_ERROR" then return "COMPILE_ERROR|" .. diag_signature(detail) end
    if status == "STDOUT_DIFF" then return status .. "|" .. ((detail or ""):match("ref=.*") or "") end
    if status == "CRASH" then return status .. "|" .. ((detail or ""):match("signal %d+") or "") end
    return status
  end

  -- Reduce a failing program while the exact failure identity is preserved,
  -- and optionally keep the result as a regression. Works for COMPILE_ERROR.
  local function reduce_and_save(source, seed, level, status, detail, ref_rc, ref_out)
    if not opts.reduce then return end
    local want = signature(status, detail)
    local function predicate(candidate)
      local probe = work .. "/probe.lua"
      lab.writefile(probe, candidate)
      local pexe, perr = lab.compile(probe, { level = level, outdir = work .. "/reduce_build" })
      if not pexe then return signature("COMPILE_ERROR", perr) == want end
      if status == "COMPILE_ERROR" then return false end
      local prc, pout, pperr = lab.run_exe(pexe)
      return signature(lab.classify(ref_rc, ref_out, prc, pout, pperr)) == want
    end
    local minimal, calls = reducer.reduce(source, predicate)
    local mfile = string.format("%s/min_%d_O%d.lua", work, seed, level)
    lab.writefile(mfile, minimal)
    record({ seed = seed, level = level, status = "REDUCED",
      detail = string.format("%d -> %d bytes in %d probes: %s",
        #source, #minimal, calls, mfile), file = mfile })
    if opts.save then
      local dir = os.getenv("FUZZ_REGRESSIONS_DIR") or (lab.quality .. "/corpus/fuzz-regressions")
      lab.mkdirp(dir)
      local saved = string.format("%s/seed%d_O%d_%s.lua", dir, seed, level, status)
      lab.writefile(saved, minimal)
      print("saved regression: " .. saved)
    end
  end

  for i = 0, opts.count - 1 do
    local seed = opts.seed + i
    local source = gen.program(seed)
    local file = string.format("%s/p_%d.lua", work, seed)
    lab.writefile(file, source)
    local ref_rc, ref_out, ref_err = lab.reference_run(file)
    if lab.killed(ref_rc) or ref_rc ~= 0 then
      record({ seed = seed, status = "GENERATOR_ERROR",
        detail = "reference " .. lab.exit_label(ref_rc) .. ": " .. ref_err:gsub("%s+$", ""):sub(1, 200),
        file = file })
    else
      for _, level in ipairs(opts.levels) do
        local exe, err = lab.compile(file, { level = level, outdir = work .. "/build" })
        if not exe then
          record({ seed = seed, level = level, status = "COMPILE_ERROR", detail = err, file = file })
          reduce_and_save(source, seed, level, "COMPILE_ERROR", err, ref_rc, ref_out)
        else
          local rc, out, stderr = lab.run_exe(exe)
          local status, detail = lab.classify(ref_rc, ref_out, rc, out, stderr)
          record({ seed = seed, level = level, status = status, detail = detail, file = file, exe = exe })
          if status ~= "OK" then reduce_and_save(source, seed, level, status, detail, ref_rc, ref_out) end
        end
      end
      if opts.gcstress > 0 and #opts.levels > 0 then
        local exe = lab.compile(file, { level = 1, outdir = work .. "/build" })
        if exe then
          local rc, out, stderr = lab.run_exe(exe, { env = "LUANC_GCSTRESS=" .. opts.gcstress })
          local status, detail = lab.classify(ref_rc, ref_out, rc, out, stderr)
          record({ seed = seed, level = "gc" .. opts.gcstress, status = status, detail = detail, file = file })
        end
      end
    end
  end
elseif opts.mode == "invalid" then
  for i = 0, opts.count - 1 do
    local seed = opts.seed + i
    local source = gen.invalid(seed)
    local file = string.format("%s/bad_%d.lua", work, seed)
    lab.writefile(file, source)
    local cmd = table.concat({
      lab.host_lua, lab.shquote(lab.luanc .. "/compiler/tools/luanc.lua"),
      "check", lab.shquote(file),
    }, " ")
    local rc, out, err = lab.exec(cmd, { timeout = 30 })
    local status, detail
    if rc == 124 then status, detail = "TIMEOUT", "frontend did not finish in 30s"
    elseif rc >= 128 then status, detail = "CRASH", lab.exit_label(rc) .. " " .. err:sub(1, 200)
    elseif rc == 0 then status, detail = "ACCEPTED", "mutated source is still valid Lua"
    elseif rc == 1 then
      local stage = err:match(":%d+: (%a+):") or err:match(":%d+:%d+: (%a+):")
      if stage == "internal" or err:find("internal error", 1, true) then
        status, detail = "INTERNAL", err:gsub("%s+$", ""):sub(1, 300)
      elseif not stage then
        status, detail = "BAD_DIAG", err:gsub("%s+$", ""):sub(1, 300)
      elseif not err:find(":%d+:%d+: ", 1) then
        -- clean rejection, but the documented file:line:col prefix is
        -- missing the column (QA-010): recorded, not a robustness failure.
        status, detail = "DIAG_FORMAT", err:gsub("%s+$", ""):sub(1, 300)
      else
        status, detail = "CLEAN_REJECT", stage
      end
    else
      status, detail = "UNEXPECTED_EXIT", "exit " .. rc .. " " .. err:sub(1, 200)
    end
    record({ seed = seed, status = status, detail = detail, file = file })
  end
else
  error("unknown mode " .. opts.mode)
end

local summary = { total = #results, failed = #failures, by_status = {} }
for _, r in ipairs(results) do summary.by_status[r.status] = (summary.by_status[r.status] or 0) + 1 end
local report = {
  pin = lab.pins(),
  mode = opts.mode, seed = opts.seed, count = opts.count, levels = opts.levels,
  gcstress = opts.gcstress, summary = summary, results = results,
}
lab.writefile(opts.json, json.encode(report) .. "\n")

local md = {
  "# Differential fuzz report (" .. opts.mode .. ")",
  string.format("- Seed range: %d..%d; levels: %s; GC stress: %s",
    opts.seed, opts.seed + opts.count - 1, table.concat(opts.levels, ","),
    opts.gcstress > 0 and tostring(opts.gcstress) or "off"),
  "- Pins: product `" .. lab.pins().product:sub(1, 7) .. "`, LuaNC `" .. lab.pins().luanc:sub(1, 7) .. "`",
  string.format("- Result: **%d runs, %d failed**", summary.total, summary.failed),
}
if summary.failed > 0 then
  md[#md + 1] = "\n| Status | Seed | Level | Detail |\n| --- | --- | --- | --- |"
  for _, r in ipairs(failures) do
    md[#md + 1] = string.format("| %s | %d | %s | %s |", r.status, r.seed, tostring(r.level),
      (r.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 240))
  end
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")

print(string.format("\n%d runs, %d failed", summary.total, summary.failed))
print("work directory: " .. work)
os.exit(summary.failed == 0 and 0 or 1)
