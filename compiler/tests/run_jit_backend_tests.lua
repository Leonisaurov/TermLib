-- Direct native backend harness tests for x86-64 and AArch64.
--
-- Writes small source chunks, compiles them through the target IR emitter
-- into LNCJIT1 blobs, builds a C harness that embeds the runtime and
-- exercises install/open/call directly (no dlopen), then runs it natively
-- or through LUANC_RUNNER (for example "qemu-aarch64 -L /usr/aarch64-linux-gnu").
--
-- Environment:
--   LUANC_JIT_TARGET=x64|arm64 (default: host arch)
--   CC, LUANC_CFLAGS, LUANC_HARNESS_CFLAGS (e.g. -static for Bionic)
--   LUANC_HARNESS_STUB_DLOPEN=1 (static libc without dlopen symbols)
--   LUANC_RUNNER (command prefix for cross/QEMU execution)
--   LUANC_IR_ONLY=1 (run only the experimental C IR closure fixture)
--   LUA (reference interpreter for expected outputs)

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
if here:sub(1, 1) ~= "/" then
  local pwd = io.popen("pwd"):read("*l")
  here = (pwd or ".") .. "/" .. here
end
local root = here .. "/.."
local runtime = root .. "/src/luanc/backend/c/runtime"
package.path = here .. "/?.lua;" .. root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path
local T = require("support")

local function uname_arch()
  local p = io.popen("uname -m 2>/dev/null")
  local a = p and p:read("*l") or ""
  if p then p:close() end
  return a
end
local target = os.getenv("LUANC_JIT_TARGET")
if not target or target == "" then
  local a = uname_arch()
  target = (a == "aarch64" or a == "arm64") and "arm64" or "x64"
end
if target ~= "x64" and target ~= "arm64" then
  print("unknown LUANC_JIT_TARGET " .. target); os.exit(2)
end

local cc = os.getenv("CC") or "cc"
local runner = os.getenv("LUANC_RUNNER") or ""
if runner ~= "" then runner = runner .. " " end
local base = os.getenv("TMPDIR") or "/tmp"
local work = string.format("%s/luanc-jit-%s-%d-%d", base:gsub("/$", ""), target,
  os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(work)))

local passed, failed = 0, 0
local function ok(name) passed = passed + 1; io.write("ok   " .. name .. "\n") end
local function fail(name, msg) failed = failed + 1; io.write("FAIL " .. name .. " " .. msg .. "\n") end

local function build_harness()
  local cflags = os.getenv("LUANC_CFLAGS") or ""
  local hflags = os.getenv("LUANC_HARNESS_CFLAGS") or ""
  local stub = os.getenv("LUANC_HARNESS_STUB_DLOPEN")
  local cmd = string.format("%s %s %s %s -DLNC_DYNAMIC=1 -DLNC_EXPERIMENTAL_IR_INTERP=1 -DLNC_RUNTIME_SIG=%s -I%s -o %s %s %s %s %s -lm",
    cc, hflags, cflags, stub and ("-DLNC_HARNESS_STUB_DLOPEN=" .. stub) or "",
    T.shquote('"harness"'), T.shquote(runtime), T.shquote(work .. "/harness"),
    T.shquote(here .. "/dynamic/jit_harness.c"),
    T.shquote(runtime .. "/luanc_lib.c"), T.shquote(runtime .. "/luanc_co.c"),
    T.shquote(runtime .. "/luanc_pattern.c"))
  local log = work .. "/cc.log"
  local okc = T.run(cmd .. " > " .. T.shquote(log) .. " 2>&1")
  if not okc then return false, T.readfile(log) or "" end
  return true, ""
end

-- In-process blob generation with the selected target emitter.
local parser = require("luanc.frontend.parser")
local resolver = require("luanc.semantic.resolve")
local lower = require("luanc.ir.lower")
local verify = require("luanc.ir.verify")
local fold = require("luanc.optimize.fold")
local target_emit = require("luanc.backend." .. target .. ".emit")
local serialize_lncir = require("luanc.ir.serialize_lncir")
local function write_ir_fixture(source, path)
  local ast = parser.parse(source, "=runtime_ir_test")
  local lowered = lower.lower(resolver.resolve(ast, "=runtime_ir_test"), { source = "=runtime_ir_test" })
  local bytes, first_ins = serialize_lncir.serialize(lowered)
  local f = assert(io.open(path, "wb")); f:write(bytes); f:close()
  return first_ins
end
local function malformed_deep_capture(source, path)
  local ast = parser.parse(source, "=malformed_nested_capture")
  local lowered = lower.lower(resolver.resolve(ast, "=malformed_nested_capture"),
    { source = "=malformed_nested_capture" })
  local bytes = serialize_lncir.serialize(lowered)
  local damaged = { bytes:byte(1, #bytes) }
  local function get16(at) return damaged[at] + damaged[at + 1] * 256 end
  local function get32(at) return damaged[at] + damaged[at + 1] * 256 +
    damaged[at + 2] * 65536 + damaged[at + 3] * 16777216 end
  local function visit(base)
    local nconst, at = get16(base + 10), base + 16
    for _ = 1, nconst do
      local tag = damaged[at]; at = at + 1
      if tag == 1 then at = at + 1
      elseif tag == 2 or tag == 3 then at = at + 8
      elseif tag == 4 then local n = get16(at); at = at + 2 + n
      elseif tag == 5 then
        local plen, p = get32(at), at + 4
        local child_len, nup = get32(p), get16(p + 4)
        local desc, child = p + 6, p + 6 + nup * 3
        if visit(child) then return true end
        for i = 0, nup - 1 do
          local d = desc + i * 3
          if damaged[d] == 2 then
            damaged[d + 1], damaged[d + 2] = 255, 255
            return true
          end
        end
        if child + child_len > p + plen then error("malformed test serializer layout") end
        at = p + plen
      elseif tag ~= 0 then error("unknown test serializer constant") end
    end
    return false
  end
  assert(visit(1), "test fixture had no parent-upvalue capture to corrupt")
  local out = {}
  for i, b in ipairs(damaged) do out[i] = string.char(b) end
  local f = assert(io.open(path, "wb")); f:write(table.concat(out)); f:close()
end
local function gen_blob(name, source)
  local okg, blob = pcall(function()
    local chunk = parser.parse(source, "=jit_test")
    local resolved = resolver.resolve(chunk, "=jit_test")
    local lowered = lower.lower(resolved, { source = "=jit_test" })
    local rootfn = lowered.functions[1]
    rootfn.upvalues = { { name = "_ENV", from_upvalue = 1 } }
    verify.verify_all(lowered)
    fold.run(lowered)
    local b = target_emit.emit(lowered, {
      optimize = 1, source_text = source, source_kind = 2,
      entry_mode = 1, entry_id = 0, entry_nup = #rootfn.upvalues,
      env_upvalue = true,
    })
    local out = work .. "/" .. name .. ".blob"
    local f = assert(io.open(out, "wb"))
    f:write(b)
    f:close()
    return b
  end)
  if not okg then return nil, tostring(blob) end
  return blob
end

local function run_harness(args, timeout, envprefix)
  local cmd = string.format("%s%s%s %s", envprefix and (envprefix .. " ") or "",
    runner, T.shquote(work .. "/harness"), args)
  local c = T.capture(T.timeout_prefix(timeout or 20) .. cmd,
    work .. "/h.out", work .. "/h.err", work .. "/h.code")
  return c, T.readfile(work .. "/h.out") or "", T.readfile(work .. "/h.err") or ""
end

local built, buildlog = build_harness()
if os.getenv("LUANC_IR_SETLIST_ONLY") == "1" then
  if not built then
    fail("build table-list runtime harness", (buildlog or ""):gsub("\n", " | "))
  else
    local path = work .. "/runtime-open-table-list.lncir"
    local first = write_ir_fixture(
      "local t = { 'prefix', many() }; return t[1], t[2], t[3], t[4], t[5], t[6], t[18]", path)
    local code, out, herr = run_harness("--ir-setlist " .. T.shquote(path) .. " " .. tostring(first), 10)
    if code == "0" and out:find("OK LNCIR1 open table%-list calls preserve values and roots in two states") then
      ok("LNCIR1 open table-list preserves nil holes, allocated values, bounds, and state isolation")
    else
      fail("LNCIR1 open table-list semantics", T.exit_label(code) .. " " .. out .. " " .. herr)
    end
  end
  T.run("rm -rf " .. T.shquote(work))
  io.write(string.format("\n%d passed, %d failed\n", passed, failed))
  os.exit(failed == 0 and 0 or 1)
end
if os.getenv("LUANC_IR_VARARG_SETLIST_ONLY") == "1" then
  if not built then
    fail("build open-vararg table-list harness", (buildlog or ""):gsub("\n", " | "))
  else
    local path = work .. "/runtime-open-vararg-table-list.lncir"
    local first = write_ir_fixture(
      "local t = { 'prefix', ... }; return t[1], t[2], t[3], t[4], t[5], t[6], t[17]", path)
    local code, out, herr = run_harness("--ir-vararg-setlist " .. T.shquote(path) .. " " .. tostring(first), 10)
    if code == "0" and out:find("OK LNCIR1 open vararg table%-list preserves counts, roots, and state isolation") then
      ok("LNCIR1 open vararg table-list preserves counts, roots, bounds, and state isolation")
    else
      fail("LNCIR1 open vararg table-list semantics", T.exit_label(code) .. " " .. out .. " " .. herr)
    end
  end
  T.run("rm -rf " .. T.shquote(work))
  io.write(string.format("\n%d passed, %d failed\n", passed, failed))
  os.exit(failed == 0 and 0 or 1)
end
if os.getenv("LUANC_IR_VARARG_ONLY") == "1" then
  if not built then
    fail("build vararg runtime harness", (buildlog or ""):gsub("\n", " | "))
  else
    local code, out, herr = run_harness("--ir-vararg", 30)
    if code == "0" and out:find("OK LNCIR1 varargs and common top%-window calls in two states") then
      ok("LNCIR1 open vararg calls preserve fixed results, limits, and roots in two states")
    else
      fail("LNCIR1 fixed/open vararg semantics", T.exit_label(code) .. " " .. out .. " " .. herr)
    end
  end
  T.run("rm -rf " .. T.shquote(work))
  io.write(string.format("\n%d passed, %d failed\n", passed, failed))
  os.exit(failed == 0 and 0 or 1)
end
if not built then
  fail("build harness", (buildlog or ""):gsub("\n", " | "))
else
  local ir_source = "ANSWER = VALUE + 1; if VALUE < 4 then return ANSWER * 3, -9007199254740993 // 3 else return 7, -9007199254740993 // 3 end"
  local ir_path = work .. "/runtime-subset.lncir"
  local zero_path = work .. "/runtime-zero-div.lncir"
  local table_path = work .. "/runtime-table.lncir"
  local call_path = work .. "/runtime-fixed-call.lncir"
  local ir_ok, ir_msg = pcall(write_ir_fixture, ir_source, ir_path)
  if ir_ok then
    write_ir_fixture("return 1 // 0", zero_path)
    local table_first = write_ir_fixture(
      "local t = { score = VALUE }; t.extra = VALUE * 2; t[1] = t.score + t.extra; return t.score, t.extra, t[1]",
      table_path)
    local call_first = write_ir_fixture("local result = game_add(VALUE, 4); return result", call_path)
    local env1, env2 = { VALUE = 2 }, { VALUE = 5 }
    local oracle1, oracle1b = assert(load(ir_source, "=runtime_ir_test", "t", env1))()
    local oracle2, oracle2b = assert(load(ir_source, "=runtime_ir_test", "t", env2))()
    local first_ins = ir_msg
    local code, out, herr = run_harness(table.concat({ "--ir-eval", T.shquote(ir_path), "2", "5",
      tostring(oracle1), tostring(oracle2), tostring(oracle1b), tostring(first_ins), T.shquote(zero_path),
      T.shquote(table_path), tostring(table_first), T.shquote(call_path), tostring(call_first) }, " "), 10)
    if code == "0" and out:match("OK LNCIR1 runtime interpreter") then
      ok("callable C IR closure matches PUC Lua 5.4")
    else
      fail("callable C IR closure", T.exit_label(code) .. " " .. out .. " " .. herr)
    end
    local malformed_path = work .. "/malformed-grandchild-capture.lncir"
    local malformed_ok, malformed_msg = pcall(malformed_deep_capture,
      "SIDE=1; local function outer() local shared=0; return function() " ..
      "return function(n) shared=shared+n; return shared end end end; local factory=outer(); return factory",
      malformed_path)
    if malformed_ok then
      local bad_code, bad_out, bad_err = run_harness(
        "--ir-reject " .. T.shquote(malformed_path), 10, "env LUANC_IR_DEBUG=1")
      if bad_code == "0" and
          bad_out:find("OK malformed nested capture rejected before effects", 1, true) and
          bad_err:find("luanc ir: invalid serialized window program", 1, true) then
        ok("deep malformed upvalue descriptor rejected before effects")
      else
        fail("deep malformed upvalue descriptor", T.exit_label(bad_code) .. " " .. bad_out .. " " .. bad_err)
      end
    else
      fail("build malformed nested-capture fixture", tostring(malformed_msg))
    end
    local function debug_reject(label, bytes, expected)
      local path = work .. "/diagnostic-" .. label .. ".lncir"
      T.writefile(path, bytes)
      local code, out, herr = run_harness(
        "--ir-reject " .. T.shquote(path), 10, "env LUANC_IR_DEBUG=1")
      if code == "0" and out:find("OK malformed nested capture rejected before effects", 1, true) and
          herr:find(expected, 1, true) then
        ok("debug diagnostic: " .. label)
      else
        fail("debug diagnostic: " .. label,
          T.exit_label(code) .. " " .. (out or "") .. " " .. (herr or ""))
      end
    end
    local function ir_header(nregs, nconst, nins)
      return "LNCIR1\0\0" .. string.pack("<I2I2I4", nregs, nconst, nins)
    end
    debug_reject("bad-header", "NOT-LNCIR",
      "invalid serialized window program len=9 regs=0 consts=0 ins=0 pc=0")
    debug_reject("truncated-constant", ir_header(2, 1, 1) .. string.char(4),
      "invalid serialized window program len=17 regs=2 consts=1 ins=1 pc=0")
    debug_reject("truncated-instructions", ir_header(2, 0, 1),
      "invalid serialized window program len=16 regs=2 consts=0 ins=1 pc=0")
    debug_reject("invalid-opcode", ir_header(2, 0, 1) .. string.char(255) .. string.rep("\0", 8),
      "invalid serialized window program len=25 regs=2 consts=0 ins=1 pc=0 op=255 x=0 y=0 z=0 imm=0")
  else
    fail("experimental C IR interpreter fixture", tostring(ir_msg))
  end
end

if os.getenv("LUANC_IR_ONLY") ~= "1" then
  local policy_code, policy_out, policy_err = run_harness("--policy", 10)
  if policy_code == "0" and policy_out:match("OK per%-state load policy") then
    ok("per-state load policy fails closed")
  else
    fail("per-state load policy fails closed", T.exit_label(policy_code) .. " " .. policy_out .. " " .. policy_err)
  end
  -- 1. Execution coverage (values, tables, loops, closures, varargs,
  --    globals, metatables, error handling).
  local cases = {
    { "arith", "return 40 + 2", 42 },
    { "table", "local t={} for i=1,5 do t[i]=i*i end return t[3]", 9 },
    { "global", "return XX + 1", 8 },
    { "closure", "local function f(x) return x*2 end return f(21)", 42 },
    { "vararg", "local function f(...) return #{...} end return f(1,2,3)", 3 },
    { "andor", "return (nil or 3) and 4", 4 },
    { "field", "local t={a=2} return t.a + 5", 7 },
    { "strings", "local s='ab' .. 'cd' return #s", 4 },
    { "while", "local i=0 while i<10 do i=i+1 end return i", 10 },
    { "cmp", "local t={a=1,b=2} return (t.a < t.b) and 1 or 0", 1 },
    { "upval", "local x=10 local function g() x=x+1 return x end g() g() return x", 12 },
    { "call", "local f=function(a,b) return a*b end return f(6,7)", 42 },
    { "genericfor", "local t={5,6,7} local s=0 for _,v in ipairs(t) do s=s+v end return s", 18 },
    { "recursion", "local function f(n) if n<=1 then return 1 end return n*f(n-1) end return f(5)", 120 },
    { "multiret", "return select(2, 10, 20)", 20 },
    { "repeat", "local x=0 repeat x=x+1 until x>=5 return x", 5 },
    { "break", "local x=0 for i=1,10 do if i==4 then break end x=x+i end return x", 6 },
    { "pcall", "local ok = pcall(function() error('boom') end) return ok and 1 or 2", 2 },
    { "meta", "local t = setmetatable({}, {__index=function() return 77 end}) return t.missing", 77 },
    { "swap", "local a,b,c = 1,2,3 a,b = b,a return a*10+b", 21 },
    { "bitwise", "return 3 & 1 | 4", 5 },
    { "nestedfor", "local s=0 for i=1,4 do for j=1,4 do s=s+i*j end end return s", 100 },
    { "args", "local a,b = ... return a*b", 42, { "6", "7" } },
  }
  local exec_ok, exec_fail = 0, nil
  for _, c in ipairs(cases) do
    local blob, err = gen_blob(c[1], c[2])
    if not blob then
      exec_fail = c[1] .. ": " .. tostring(err):gsub("\n.*", "")
      break
    end
    T.writefile(work .. "/case.blob", blob)
    local extra = c[4] and (" " .. table.concat(c[4], " ")) or ""
    local code, out, herr = run_harness(T.shquote(work .. "/case.blob") .. " " .. c[3] .. extra, 30)
    if code ~= "0" or not out:find("^OK ") then
      exec_fail = string.format("%s: exit %s out=%s err=%s", c[1], T.exit_label(code),
        (out or ""):gsub("\n", " "), (herr or ""):gsub("\n", " ") .. " " .. tostring(err or ""))
      break
    end
    exec_ok = exec_ok + 1
  end
  if exec_fail then fail(target .. " execution", exec_fail)
  else ok(target .. " direct execution (" .. exec_ok .. " programs)") end

  -- 2. Malformed native blobs are rejected without crashing.
  local baseblob = gen_blob("malformed_base", "return 1 + 2")
  if not baseblob then
    fail("malformed fixtures", "cannot generate base blob")
  else
    local function u32(s, pos) return string.unpack("<I4", s, pos) end
    local function put32(s, pos, v)
      return s:sub(1, pos - 1) .. string.pack("<I4", v) .. s:sub(pos + 4)
    end
    local mutants = {
      { "empty", "" },
      { "short", baseblob:sub(1, 20) },
      { "trunc_half", baseblob:sub(1, math.floor(#baseblob / 2)) },
      { "trunc_tail", baseblob:sub(1, #baseblob - 1) },
      { "magic", "X" .. baseblob:sub(2) },
      { "version", put32(baseblob, 9, 999) },
      { "code_unaligned", put32(baseblob, 13, u32(baseblob, 13) + 1) },
      { "huge_data", put32(baseblob, 17, 0xFFFFFFF0) },
      { "entry_oob", put32(baseblob, 33, 0xFFFFFFFE) },
      { "entry_code_oob", put32(baseblob, 29, 0xFFFFFFF0) },
      { "ftab_oob", put32(baseblob, 49, 0xFFFFFFF0) },
      { "huge_nfuncs", put32(baseblob, 45, 0x7FFFFFFF) },
      { "huge_nfix", put32(baseblob, 21, 0x7FFFFFFF) },
      { "entry_nup", put32(baseblob, 41, 1000) },
      { "source_oob", put32(baseblob, 53, 0xFFFFFFF0) },
    }
    local bad_ok = 0
    local bad_fail = nil
    for _, m in ipairs(mutants) do
      T.writefile(work .. "/bad.blob", m[2])
      local code, out, herr = run_harness(T.shquote(work .. "/bad.blob") .. " --reject", 10)
      if code == "0" and out:find("^REJECTED") then bad_ok = bad_ok + 1
      else
        bad_fail = string.format("%s: exit %s out=%s err=%s", m[1], T.exit_label(code),
          (out or ""):gsub("\n", " "), (herr or ""):gsub("\n", " "))
        break
      end
    end
    if bad_fail then fail(target .. " malformed rejection", bad_fail)
    else ok(target .. " malformed blobs rejected (" .. bad_ok .. " mutations)") end
  end

  -- 3. Independent states stay isolated; closing one does not affect another.
  local stateblob = gen_blob("states", "return XX + 1")
  if stateblob then
    T.writefile(work .. "/states.blob", stateblob)
    local code, out = run_harness(T.shquote(work .. "/states.blob") .. " --states", 20)
    if code == "0" and out:find("^OK states ") then ok(target .. " multiple states isolated")
    else fail(target .. " states", string.format("exit %s out=%s", T.exit_label(code), (out or ""):gsub("\n", " "))) end
  else
    fail(target .. " states", "cannot generate blob")
  end

  -- 4. Repeated opening/release with full GC keeps executable mappings valid.
  local lifeblob = gen_blob("lifecycle", "local n = ... return n * 3")
  if lifeblob then
    T.writefile(work .. "/lifecycle.blob", lifeblob)
    local code, out = run_harness(T.shquote(work .. "/lifecycle.blob") .. " --lifecycle", 30)
    -- sum 3*i for i=1..200 = 3*20100 = 60300
    if code == "0" and out:find("OK lifecycle 60300") then ok(target .. " GC/reopen lifecycle")
    else fail(target .. " lifecycle", string.format("exit %s out=%s", T.exit_label(code), (out or ""):gsub("\n", " "))) end
  else
    fail(target .. " lifecycle", "cannot generate blob")
  end
end

T.run("rm -rf " .. T.shquote(work))
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
