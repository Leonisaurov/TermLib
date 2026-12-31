-- End-to-end test of the opt-in source -> LNCIR1 -> C closure path and the
-- narrow IR-first hot-JIT tier. The test prebuilds the embedded fast
-- frontend, then proves the generated host executes loaded code without
-- invoking either CLI or CC.
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
assert(os.getenv("LUANC_GCSTRESS") == nil,
  "unset LUANC_GCSTRESS for build phases; use LUANC_IR_RUN_GCSTRESS for host execution")
if here:sub(1, 1) ~= "/" then
  local p = io.popen("pwd")
  here = (p and p:read("*l") or ".") .. "/" .. here
  if p then p:close() end
end
local root = here .. "/.."
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. here .. "/?.lua;" .. package.path
local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local T = require("support")
local srcdir = root .. "/src"
local document_case = {
  source_path = root .. "/../src/termlib/document_indexed.lua",
  trace_path = here .. "/fixtures/ir_document_indexed_trace.lua",
  close_path = here .. "/fixtures/ir_len_for_close.lua",
}
local runtime = srcdir .. "/luanc/backend/c/runtime"
local cli_source = here .. "/../tools/luanc.lua"
local event_fixture = assert(T.readfile(here .. "/fixtures/ir_event_open_results.lua"))
local game_fixture = assert(T.readfile(here .. "/fixtures/ir_game_loop.lua"))
local mixed = {
  helper_source = assert(T.readfile(here .. "/fixtures/ir_game_physics_helper.lua")),
  outer_source = assert(T.readfile(here .. "/fixtures/ir_game_mixed_outer.lua")),
}
local numeric_sources = {
  add = "local a,b = ...; return a + b",
  div = "local a,b = ...; return a / b",
  idiv = "local a,b = ...; return a // b",
  mod = "local a,b = ...; return a % b",
}
local numeric_for_source = "local n=...; local checksum=0; for i=1,n do checksum=(checksum+(i%997)*(i%97))%1000000007 end; return checksum"
do
  local numeric_for_oracle = assert(load(numeric_for_source, "=PUC-numeric-for-oracle", "t", {}))
  assert(numeric_for_oracle(64) == 89440 and numeric_for_oracle(0) == 0 and
    numeric_for_oracle(3.5) == 14 and numeric_for_oracle("3") == 14,
    "PUC Lua 5.4.9 numeric-for oracle changed")
  local document_source = assert(T.readfile(document_case.source_path))
  local document_trace_source = assert(T.readfile(document_case.trace_path))
  local document_puc_module = assert(load(document_source, "@termlib/document_indexed.lua", "t", _G))()
  local document_puc_env = setmetatable({ DOC_DOCUMENT = document_puc_module }, { __index = _G })
  local document_puc_trace = assert(load(document_trace_source,
    "@ir_document_indexed_trace.lua", "t", document_puc_env))()
  document_case.summary = document_puc_trace(3, 0)
  document_case.stress_summary = document_puc_trace(1, 0)
  document_case.pregen_cases = {
    { iterations = 30, seed = 17 },
    { iterations = 100, seed = 91 },
    { iterations = 600, seed = 101 },
    { iterations = 1000, seed = 777 },
  }
  for _, case in ipairs(document_case.pregen_cases) do
    case.expected = document_puc_trace(case.iterations, case.seed)
  end
  assert(document_case.summary == "iterations=3;seed=0;checksum=276;final_bytes=24;lines=4;nodes=2;lua_heap_estimate=2418",
    "PUC Lua 5.4.9 indexed-document trace oracle changed: " .. document_case.summary)
  local close_source = assert(T.readfile(document_case.close_path))
  local a, b, c, d = assert(load(close_source, "@ir_len_for_close.lua", "t", _G))()
  document_case.close_summary = table.concat({ tostring(a), tostring(b), tostring(c), tostring(d) }, ":")
  assert(document_case.close_summary == "2:8:1:10",
    "PUC Lua 5.4.9 LEN/FOR/CLOSE capture oracle changed: " .. document_case.close_summary)
end
do
  local function oracle(source, ...)
    return assert(load(source, "=PUC-numeric-jit-oracle", "t", {}))(...)
  end
  assert(oracle(numeric_sources.add, math.maxinteger, 1) == math.mininteger and
    oracle(numeric_sources.add, math.mininteger, -1) == math.maxinteger,
    "PUC Lua 5.4 integer addition wrap oracle mismatch")
  assert(oracle(numeric_sources.add, 1.5, 2) == 3.5 and
    oracle(numeric_sources.add, "2.5", 4) == 6.5,
    "PUC Lua 5.4 mixed/string numeric coercion oracle mismatch")
  assert(oracle(numeric_sources.add, 10, 4, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14) == 14 and
    oracle(numeric_sources.add, 10, 4, table.unpack({ [1] = 1, [3] = "held", [20] = 20 }, 1, 20)) == 14,
    "PUC Lua 5.4 fixed-prefix argument-window oracle mismatch")
  assert(oracle(numeric_sources.div, 1, 0) == math.huge and
    oracle(numeric_sources.div, -1, 0) == -math.huge and
    oracle(numeric_sources.div, 0, 0) ~= oracle(numeric_sources.div, 0, 0),
    "PUC Lua 5.4 floating division by zero oracle mismatch")
  assert(oracle(numeric_sources.idiv, -7, 3) == -3 and
    oracle(numeric_sources.mod, -7, 3) == 2,
    "PUC Lua 5.4 floor division/modulo oracle mismatch")
  local add = assert(load(numeric_sources.add, "=PUC-add-oracle", "t", {}))
  assert(not pcall(add) and not pcall(add, nil, 2) and not pcall(add, "not numeric", 2) and
    add(6, 7) == 13, "PUC Lua 5.4 numeric error/recovery oracle mismatch")
  local metamethod_calls = 0
  local operand = setmetatable({}, { __add = function(_, rhs)
    metamethod_calls = metamethod_calls + 1
    return rhs * 2
  end })
  assert(add(operand, 9) == 18 and metamethod_calls == 1,
    "PUC Lua 5.4 arithmetic metamethod oracle mismatch")
  local error_calls = 0
  local error_operand = setmetatable({}, { __add = function()
    error_calls = error_calls + 1
    error("numeric metamethod failure")
  end })
  local metamethod_ok = pcall(add, error_operand, 1)
  assert(not metamethod_ok and error_calls == 1 and add(2, 3) == 5,
    "PUC Lua 5.4 metamethod error/recovery oracle mismatch")
  for _, op in ipairs({ "idiv", "mod" }) do
    local fn = assert(load(numeric_sources[op], "=PUC-zero-oracle", "t", {}))
    local ok = pcall(fn, 1, 0)
    assert(not ok, "PUC Lua 5.4 zero divisor unexpectedly succeeded for " .. op)
  end
end
local game_frames = 1000
local game_oracle_factory = assert(load(game_fixture, "=PUC-game-script", "t", {}))
local game_oracle_run = game_oracle_factory()
local game_oracle_values = table.pack(game_oracle_run(game_frames))
local function game_result_summary(values)
  local fields = {}
  for i = 1, values.n do fields[i] = tostring(values[i]) end
  return table.concat(fields, ":")
end
local game_oracle_summary = game_result_summary(game_oracle_values)
assert(game_oracle_summary == "1000:2500:500:250500:250:250:750:1000",
  "PUC Lua 5.4.9 representative game-loop oracle mismatch")
do
  local events = {
    { id = 1, speed = 2, mass = 1 },
    { id = 2, speed = 3, mass = 2 },
    { id = 3, speed = 4, mass = 1 },
  }
  local state = { frames = 0, score = 0, order = 0 }
  local env = { state = state }
  env.physics = assert(load(mixed.helper_source, "=PUC-game-physics-helper", "t", env))
  local outer = assert(load(mixed.outer_source, "=PUC-game-mixed-outer", "t", env))
  local bad_args = { [1] = "bad", [2] = 4, [4] = 11 }
  local ok, err = pcall(env.physics, table.unpack(bad_args, 1, 20))
  assert(not ok and type(err) == "string" and env.physics(5, 4) == 37,
    "PUC Lua 5.4.9 mixed helper protected-error oracle mismatch")
  local first = {}
  for frame = 1, 100000 do
    env.event = events[(frame - 1) % #events + 1]
    local actual = table.pack(outer())
    local points = env.event.speed * env.event.speed + env.event.mass * 3
    assert(actual.n == 3 and actual[1] == frame and actual[2] == state.score and
      actual[3] == points, "PUC Lua 5.4.9 mixed game helper oracle mismatch")
    if frame <= 3 then
      first[#first + 1] = table.concat({ tostring(actual[1]), tostring(actual[2]),
        tostring(actual[3]) }, ":")
    end
  end
  mixed.trace = table.concat(first, ";")
  mixed.summary = table.concat({ tostring(state.frames), tostring(state.score),
    tostring(state.order), mixed.trace }, ":")
  assert(mixed.summary == "100000:1366660:231:1:7:7;2:22:15;3:41:19",
    "PUC Lua 5.4.9 mixed interpreter/JIT game oracle changed")
end
local event_oracle_env = { pack = table.pack, EVENT = 0, EMIT = 0, ORDER = true }
local event_oracle = assert(load(event_fixture, "=PUC-open-result-event-fixture", "t", event_oracle_env))
local event_oracle_values = table.pack(event_oracle())
local function event_pack_summary(values)
  local fields = { tostring(values.n) }
  for i = 1, values.n do
    local item = values[i]
    if type(item) ~= "table" then return "invalid-event-result" end
    local pieces = { tostring(item.n) }
    for j = 1, item.n do
      local value = item[j]
      pieces[#pieces + 1] = value == nil and "_" or tostring(value)
    end
    fields[#fields + 1] = table.concat(pieces, ":")
  end
  return table.concat(fields, ";")
end
local event_oracle_summary = event_pack_summary(event_oracle_values)
assert(event_oracle_summary == "6;5:pickup:coin:_:7:_;2:pickup:coin;2:coin:pickup;" ..
  "5:assignment:coin:_:7:_;6:table-prefix:table:coin:_:7:_;" ..
  "7:pickup:middle:inner:coin:_:7:_" and event_oracle_env.EVENT == 6 and
  event_oracle_env.EMIT == 4 and event_oracle_env.ORDER,
  "PUC Lua 5.4.9 open-result event fixture oracle mismatch")
local generic_for_oracle_summary =
  "normal=16;break=1;error=generic-for-body-error;normal=16;close=normal,normal,error,normal"
local nested_close_oracle_summary =
  "normal=inner:normal,outer:normal;error=inner:body-error,outer:body-error;" ..
  "close-error=inner:body-error,outer:inner-close-error;recovery=inner:normal,outer:normal"
local generic_arity_oracle_summary = "zero=0;one=one:_:_;holes=first:_:third;nil-first=0"
local project_source_path = os.getenv("LUANC_IR_PROJECT_SOURCE")
local project_oracle_summary = ""
local project_requests = tonumber(os.getenv("LUANC_IR_PROJECT_REQUESTS") or "25") or 25
assert(project_requests >= 1 and project_requests <= 1000000 and project_requests % 1 == 0,
  "LUANC_IR_PROJECT_REQUESTS must be an integer from 1 through 1000000")
if project_source_path and project_source_path ~= "" then
  local file = assert(io.open(project_source_path, "rb"))
  local project_source = file:read("*a")
  file:close()
  local project_env = { print = function() end, setmetatable = setmetatable }
  local project_module = assert(load(project_source, "@LuaWebFramework/request.lua", "t", project_env))()
  local checksum = 0
  local project_started = os.clock()
  for i = 1, project_requests do
    local path = "/asset/" .. tostring(i % 257) .. ".html"
    local lines = {
      "GET " .. path .. " HTTP/1.1",
      "Host: example.test",
      "Accept: text/html,application/xhtml+xml",
      "User-Agent: LuaWebFramework-bench/1",
      "Connection: close",
      "X-Request-Id: " .. tostring(i),
      "X-Route-Bucket: " .. tostring(i % 17),
      "",
    }
    local index, client = 0, {}
    function client:receive(pattern)
      assert(pattern == "*l")
      index = index + 1
      return lines[index]
    end
    local request = project_module.get_request(client)
    assert(request.req.method == "GET" and request.req.path == path and request.req.protocol == "HTTP/1.1" and
      request.headers.Host == "example.test")
    checksum = checksum + #request.req.path + #request.req.method + #request.req.protocol +
      #request.headers.Host + #request.headers["X-Request-Id"] +
      #request.headers["X-Route-Bucket"]
  end
  local project_elapsed = math.max(os.clock() - project_started, 0.000001)
  project_oracle_summary = "requests=" .. tostring(project_requests) .. ";checksum=" .. tostring(checksum)
  io.write(string.format("LuaWebFramework request.lua PUC Lua 5.4.9 oracle: %s run_ms=%.3f requests_per_sec=%.0f\n",
    project_oracle_summary, project_elapsed * 1000, project_requests / project_elapsed))
end
local work = os.getenv("LUANC_IR_WORK") or
  ((os.getenv("TMPDIR") or "/tmp") .. "/luanc-ir-load-" .. tostring(os.time()))
assert(T.run("mkdir -p " .. T.shquote(work)))

local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, path in ipairs({ srcdir .. "/" .. rel .. ".lua", srcdir .. "/" .. rel .. "/init.lua" }) do
    local s = T.readfile(path)
    if s then return s, "@" .. path end
  end
end

local function compile_project(source, name, output, mode)
  return driver.compile_project(source, name, {
    emit = "exe", output = output, optimize = 1, mode = mode,
    read_module = read_module,
    backend = function(lowered, opts) return backend.compile(lowered, opts) end,
  })
end

local function report(ok, name, why)
  if ok then io.write("ok   " .. name .. "\n")
  else io.write("FAIL " .. name .. " " .. tostring(why) .. "\n") end
  return ok
end

local function elapsed(label, started)
  io.write(string.format("time  %s %.2fs\n", label, os.clock() - started))
end

local cli = work .. "/luanc-native"
local fastlib = work .. "/fastlib.so"
local host = work .. "/host"
local oracle_env = { VALUE = 2 }
local oracle_table_fn = assert(load(
  "local t={score=VALUE}; t.extra=VALUE*2; t[1]=t.score+t.extra; return t.score,t.extra,t[1]",
  "=PUC-table-oracle", "t", oracle_env))
local oracle_table = table.pack(oracle_table_fn())
assert(oracle_table[1] == 2 and oracle_table[2] == 4 and oracle_table[3] == 6)
local oracle_find_env = { find = string.find }
local oracle_find_fn = assert(load("local first,last=find('gold coin','coin'); return first,last",
  "=PUC-C-closure-oracle", "t", oracle_find_env))
local oracle_find = table.pack(oracle_find_fn())
assert(oracle_find[1] == 6 and oracle_find[2] == 9)
local oracle_hot = assert(load("return 19 + 23", "=PUC-tiered-JIT-oracle", "t", {}))
assert(oracle_hot() == 42, "PUC Lua 5.4 tiered-JIT oracle mismatch")
local tiered_loop_source = "local i=0; local sum=0; while i < 64 do i=i+1; if i < 33 then sum=sum+i*3 else sum=sum+i*5 end end; return sum"
local oracle_loop = assert(load(tiered_loop_source, "=PUC-tiered-loop-oracle", "t", {}))
assert(oracle_loop() == 9344, "PUC Lua 5.4 tiered-loop oracle mismatch")
local oracle_vararg_env = { ID = "oracle" }
local oracle_vararg = assert(load("SEEN = ID; return ID, ...", "=PUC-ir-vararg-oracle", "t", oracle_vararg_env))
local oracle_vararg_values = table.pack(oracle_vararg(11, nil, 33))
assert(oracle_vararg_values.n == 4 and oracle_vararg_values[1] == "oracle" and
  oracle_vararg_values[2] == 11 and oracle_vararg_values[3] == nil and
  oracle_vararg_values[4] == 33 and oracle_vararg_env.SEEN == "oracle")
assert(table.pack(oracle_vararg()).n == 1, "PUC Lua 5.4 zero-argument vararg return mismatch")
local oracle_fixed_vararg_env = { ID = "oracle-fixed", find = string.find }
local oracle_fixed_vararg = assert(load(
  "SEEN = ID; local a,b,c = ...; local first,last = find('gold coin','coin'); return ID, first, last, a, b, c, ...",
  "=PUC-ir-fixed-vararg-oracle", "t", oracle_fixed_vararg_env))
local oracle_fixed_values = table.pack(oracle_fixed_vararg(11, nil, 33, "extra"))
assert(oracle_fixed_values.n == 10 and oracle_fixed_values[1] == "oracle-fixed" and
  oracle_fixed_values[2] == 6 and oracle_fixed_values[3] == 9 and
  oracle_fixed_values[4] == 11 and oracle_fixed_values[5] == nil and
  oracle_fixed_values[6] == 33 and oracle_fixed_values[7] == 11 and
  oracle_fixed_values[8] == nil and oracle_fixed_values[9] == 33 and
  oracle_fixed_values[10] == "extra" and oracle_fixed_vararg_env.SEEN == "oracle-fixed")
local oracle_fixed_short = table.pack(oracle_fixed_vararg("only"))
assert(oracle_fixed_short.n == 7 and oracle_fixed_short[4] == "only" and
  oracle_fixed_short[5] == nil and oracle_fixed_short[6] == nil and oracle_fixed_short[7] == "only")
local oracle_parameter_source = [=[
local function copy(head, ...) return head, ... end
local function forward(head, ...) return copy(head, ...) end
local function list(head, ...) local t = { "prefix", head, ... }; return t[1],t[2],t[3],t[4] end
local function one(head, ...) return (...) end
local function match(head, ...) local first, last = string.find(head, ...); return first, last end
local function first_type(...) return type(...) end
local function count(...) return select("#", ...) end
local function discard(...) select(1, ...) end
return forward, list, one, match, first_type, count, discard
]=]
local oracle_parameter_factory = assert(load(oracle_parameter_source,
  "=PUC-fixed-parameter-vararg-oracle", "t", { string = string, type = type, select = select }))
local oracle_forward, oracle_list, oracle_one, oracle_match, oracle_type, oracle_count, oracle_discard = oracle_parameter_factory()
local oracle_shared = {}
local oracle_parameter_values = table.pack(oracle_forward("head", 11, nil, oracle_shared))
local oracle_list_values = table.pack(oracle_list("head", 11, nil, 33))
assert(oracle_parameter_values.n == 4 and oracle_parameter_values[1] == "head" and
  oracle_parameter_values[2] == 11 and oracle_parameter_values[3] == nil and
  oracle_parameter_values[4] == oracle_shared and oracle_list_values.n == 4 and
  oracle_list_values[1] == "prefix" and oracle_list_values[2] == "head" and
  oracle_list_values[3] == 11 and oracle_list_values[4] == nil and
  table.pack(oracle_one("head", 11, 33)).n == 1 and oracle_one("head", 11, 33) == 11 and
  select(1, oracle_match("gold coin", "coin", 6, true)) == 6 and
  select(2, oracle_match("gold coin", "coin", 6, true)) == 9 and
  oracle_count() == 0 and oracle_count(false, nil) == 2 and oracle_type(false, "ignored") == "boolean" and
  table.pack(oracle_discard("ignored")).n == 0,
  "PUC Lua 5.4 fixed-parameter vararg oracle mismatch")
local oracle_open_return = assert(load([=[
  local function outer(...) return ... end
  local function inner() return {}, "kept", nil, {} end
  return outer("prefix", inner())
]=], "=PUC-open-tail-return-oracle", "t", {}))
local oracle_open_return_values = table.pack(oracle_open_return())
assert(oracle_open_return_values.n == 5 and oracle_open_return_values[1] == "prefix" and
  type(oracle_open_return_values[2]) == "table" and oracle_open_return_values[3] == "kept" and
  oracle_open_return_values[4] == nil and type(oracle_open_return_values[5]) == "table")
local oracle_parenthesized_return = assert(load([=[
  local function outer(...) return ... end
  local function none() return end
  return outer("prefix", (none()))
]=], "=PUC-parenthesized-tail-return-oracle", "t", {}))
local oracle_parenthesized_values = table.pack(oracle_parenthesized_return())
assert(oracle_parenthesized_values.n == 2 and oracle_parenthesized_values[1] == "prefix" and
  oracle_parenthesized_values[2] == nil)
local oracle_composed_env = { SIDE = 0, pack = table.pack }
local oracle_composed_factory, oracle_composed_discard = assert(load([=[
  local function inner(fixed, ...) return fixed, ... end
  local function outer(...)
    SIDE = SIDE + 1
    local values = pack(...)
    return values.n, values[1], values[3], values[4]
  end
  local function forward(...)
    local count, first, third, fourth = outer('outer-prefix', inner('inner-prefix', ...))
    return count, first, third, fourth
  end
  local function discard(...) outer('outer-prefix', inner('inner-prefix', ...)) end
  return forward, discard
]=], "=PUC-open-vararg-call-composition-oracle", "t", oracle_composed_env))()
local oracle_composed_sparse = table.pack(oracle_composed_factory(11, nil, 33))
local oracle_composed_zero = table.pack(oracle_composed_factory())
oracle_composed_discard(11, nil, 33)
assert(oracle_composed_sparse.n == 4 and oracle_composed_sparse[1] == 5 and
  oracle_composed_sparse[2] == "outer-prefix" and oracle_composed_sparse[3] == 11 and
  oracle_composed_sparse[4] == nil and oracle_composed_zero.n == 4 and
  oracle_composed_zero[1] == 2 and oracle_composed_zero[2] == "outer-prefix" and
  oracle_composed_zero[3] == nil and oracle_composed_zero[4] == nil and
  oracle_composed_env.SIDE == 3,
  "PUC Lua 5.4 composed open-vararg call oracle mismatch")
local oracle_zero_outer_return = table.pack(assert(load([=[
  local function outer(...) return end
  local function none() return end
  return outer("prefix", none())
]=], "=PUC-zero-outer-tail-return-oracle", "t", {}))())
assert(oracle_zero_outer_return.n == 0)
local oracle_table_list_source = [=[
local function mark()
  SIDE = SIDE * 10 + 1
  return "marked"
end
local function inner()
  SIDE = SIDE * 10 + 2
  return SHARED, "kept", nil, {}, nil
end
local t = { tag = mark(), "prefix", inner() }
return t[1], t[2], t[3], t[4], t[5], t[6], t.tag, SIDE, t[2] == SHARED
]=]
local oracle_list_env1, oracle_list_env2 = { SIDE = 0, SHARED = {} }, { SIDE = 0, SHARED = {} }
local oracle_table_list1 = table.pack(assert(load(oracle_table_list_source,
  "=PUC-open-table-list-one", "t", oracle_list_env1))())
local oracle_table_list2 = table.pack(assert(load(oracle_table_list_source,
  "=PUC-open-table-list-two", "t", oracle_list_env2))())
assert(oracle_table_list1.n == 9 and oracle_table_list1[1] == "prefix" and
  oracle_table_list1[2] == oracle_list_env1.SHARED and oracle_table_list1[3] == "kept" and
  oracle_table_list1[4] == nil and type(oracle_table_list1[5]) == "table" and
  oracle_table_list1[6] == nil and oracle_table_list1[7] == "marked" and
  oracle_table_list1[8] == 12 and oracle_table_list1[9] == true and
  oracle_table_list2[2] == oracle_list_env2.SHARED and oracle_table_list2[5] ~= oracle_table_list1[5],
  "PUC Lua 5.4.9 open table-list oracle mismatch")
local oracle_parenthesized_list = table.pack(assert(load([=[
  local function inner() return "one", "two" end
  local t = { "prefix", (inner()) }
  return t[1], t[2], t[3]
]=], "=PUC-parenthesized-table-list", "t", {}))())
assert(oracle_parenthesized_list.n == 3 and oracle_parenthesized_list[1] == "prefix" and
  oracle_parenthesized_list[2] == "one" and oracle_parenthesized_list[3] == nil)
local oracle_zero_list = table.pack(assert(load([=[
  local function none() return end
  local t = { "prefix", none() }
  return t[1], t[2]
]=], "=PUC-zero-table-list", "t", {}))())
assert(oracle_zero_list.n == 2 and oracle_zero_list[1] == "prefix" and oracle_zero_list[2] == nil)
local oracle_vararg_list_source = [=[
return function(...)
  local function mark() SIDE = SIDE * 10 + 1; return "marked" end
  local t = { tag = mark(), "prefix", ... }
  return t[1], t[2], t[3], t[4], t[5], t[6], t.tag, SIDE, t[2] == SHARED
end
]=]
local oracle_vararg_list_env = { SIDE = 0, SHARED = {} }
local oracle_vararg_list_factory = assert(load(oracle_vararg_list_source,
  "=PUC-open-vararg-table-list", "t", oracle_vararg_list_env))
local oracle_vararg_list = oracle_vararg_list_factory()
local oracle_vararg_list_values = table.pack(oracle_vararg_list(
  oracle_vararg_list_env.SHARED, "kept", nil, {}, nil))
assert(oracle_vararg_list_values.n == 9 and oracle_vararg_list_values[1] == "prefix" and
  oracle_vararg_list_values[2] == oracle_vararg_list_env.SHARED and
  oracle_vararg_list_values[3] == "kept" and oracle_vararg_list_values[4] == nil and
  type(oracle_vararg_list_values[5]) == "table" and oracle_vararg_list_values[6] == nil and
  oracle_vararg_list_values[7] == "marked" and oracle_vararg_list_values[8] == 1 and
  oracle_vararg_list_values[9] == true)
local oracle_vararg_list_zero = table.pack(oracle_vararg_list())
assert(oracle_vararg_list_zero.n == 9 and oracle_vararg_list_zero[1] == "prefix" and
  oracle_vararg_list_zero[2] == nil and oracle_vararg_list_zero[7] == "marked")
local oracle_parenthesized_vararg_list = assert(load([=[
  return function(...)
    local t = { "prefix", (...) }
    return t[1], t[2], t[3]
  end
]=], "=PUC-parenthesized-vararg-table-list", "t", {}))()
local oracle_parenthesized_vararg_values = table.pack(oracle_parenthesized_vararg_list(11, 22))
assert(oracle_parenthesized_vararg_values.n == 3 and oracle_parenthesized_vararg_values[1] == "prefix" and
  oracle_parenthesized_vararg_values[2] == 11 and oracle_parenthesized_vararg_values[3] == nil)
local oracle_vararg_boundary = assert(load([=[
  return function(...) local t = { "prefix", ... }; return t[2], t[17] end
]=], "=PUC-open-vararg-table-list-16", "t", {}))()
local oracle_vararg_boundary_args = {}
for i = 1, 16 do oracle_vararg_boundary_args[i] = i end
local oracle_vararg_boundary_values = table.pack(oracle_vararg_boundary(
  table.unpack(oracle_vararg_boundary_args, 1, 16)))
assert(oracle_vararg_boundary_values.n == 2 and oracle_vararg_boundary_values[1] == 1 and
  oracle_vararg_boundary_values[2] == 16)
local oracle_closure_source = "local shared=0; local function inc() shared=shared+STEP; return shared end; local function read() return shared end; return inc,read"
local oracle_make1 = assert(load(oracle_closure_source, "=PUC-ir-closure-one", "t", { STEP = 2 }))
local oracle_make2 = assert(load(oracle_closure_source, "=PUC-ir-closure-two", "t", { STEP = 10 }))
local oracle_inc1, oracle_read1 = oracle_make1()
local oracle_inc2, oracle_read2 = oracle_make2()
assert(oracle_inc1() == 2 and oracle_read1() == 2 and oracle_inc2() == 10 and
  oracle_read2() == 10 and oracle_inc1() == 4 and oracle_read1() == 4 and oracle_read2() == 10,
  "PUC Lua 5.4 nested closure oracle mismatch")
local oracle_open_source = "return ID, select(2, 1, nil, 3, nil)"
local oracle_open_env1, oracle_open_env2 = { ID = "open-one", select = select }, { ID = "open-two", select = select }
local oracle_open1 = table.pack(assert(load(oracle_open_source, "=PUC-open-results-one", "t", oracle_open_env1))())
local oracle_open2 = table.pack(assert(load(oracle_open_source, "=PUC-open-results-two", "t", oracle_open_env2))())
assert(oracle_open1.n == 4 and oracle_open1[1] == "open-one" and oracle_open1[2] == nil and
  oracle_open1[3] == 3 and oracle_open1[4] == nil and oracle_open2[1] == "open-two")
local oracle_open_zero = table.pack(assert(load("return 9, select(3, 'a', 'b')",
  "=PUC-open-zero", "t", { select = select }))())
local oracle_open_adjusted = table.pack(assert(load("return 9, (select(2, 1, nil, 3))",
  "=PUC-open-adjusted", "t", { select = select }))())
local oracle_open_limit = table.pack(assert(load(
  "return 9, select(1, 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15)",
  "=PUC-open-limit", "t", { select = select }))())
do
local wide_fixture_source = [[
local function bounce(...) return ... end
local function packed(...) local values = pack(...); return values.n, values[1], values[64], values[96] end
local function listed(...) return { "prefix", ... } end
local function failing(...) fail(...); return 1 end
return bounce, packed, listed, failing
]]
local wide_oracle_make = assert(load(wide_fixture_source, "=PUC-wide-vararg-oracle", "t",
  { pack = table.pack, fail = function() error("wide call failure") end }))
local wide_oracle_bounce, wide_oracle_packed, wide_oracle_listed, wide_oracle_failing = wide_oracle_make()
local wide_oracle_args = {}
for i = 1, 96 do
  if i % 11 == 0 then wide_oracle_args[i] = nil
  elseif i == 64 then wide_oracle_args[i] = { marker = "rooted-table" }
  elseif i == 96 then wide_oracle_args[i] = "trailing-value"
  else wide_oracle_args[i] = i end
end
local wide_oracle_results = table.pack(wide_oracle_bounce(table.unpack(wide_oracle_args, 1, 96)))
local wide_oracle_packed_results = table.pack(wide_oracle_packed(table.unpack(wide_oracle_args, 1, 96)))
local wide_oracle_list = wide_oracle_listed(table.unpack(wide_oracle_args, 1, 96))
assert(wide_oracle_results.n == 96 and wide_oracle_results[11] == nil and
  wide_oracle_results[64] == wide_oracle_args[64] and wide_oracle_results[96] == "trailing-value" and
  wide_oracle_packed_results.n == 4 and wide_oracle_packed_results[1] == 96 and
  wide_oracle_packed_results[3] == wide_oracle_args[64] and wide_oracle_list[97] == "trailing-value" and
  table.pack(wide_oracle_bounce()).n == 0,
  "PUC Lua 5.4.9 scalable vararg oracle mismatch")
local wide_oracle_error = table.pack(pcall(wide_oracle_failing, table.unpack(wide_oracle_args, 1, 96)))
assert(not wide_oracle_error[1] and type(wide_oracle_error[2]) == "string" and
  table.pack(wide_oracle_bounce(table.unpack(wide_oracle_args, 1, 96))).n == 96,
  "PUC Lua 5.4.9 scalable vararg error/recovery oracle mismatch")
end
local oracle_nested_open = table.pack(assert(load(
  "local function get() return 7, select(2, 1, nil, 3, nil) end; return ID, get()",
  "=PUC-nested-open", "t", { ID = "nested-oracle", select = select }))())
assert(oracle_open_zero.n == 1 and oracle_open_zero[1] == 9 and
  oracle_open_adjusted.n == 2 and oracle_open_adjusted[1] == 9 and oracle_open_adjusted[2] == nil and
  oracle_open_limit.n == 16 and oracle_open_limit[1] == 9 and oracle_open_limit[16] == 15 and
  oracle_nested_open.n == 5 and oracle_nested_open[1] == "nested-oracle" and
  oracle_nested_open[2] == 7 and oracle_nested_open[3] == nil and
  oracle_nested_open[4] == 3 and oracle_nested_open[5] == nil)
local oracle_multi_source = [[
local function outer()
  local shared = 0
  return function(seed, bump)
    shared = shared + bump
    local localv = seed
    local function add(n) shared = shared + n; localv = localv + n; return shared, localv, STEP end
    local function read() return shared, localv, STEP end
    return add, read
  end
end
return outer(), outer()
]]
local oracle_env1, oracle_env2 = { STEP = 2 }, { STEP = 10 }
local oracle_outer1a, oracle_outer1b = assert(load(oracle_multi_source, "=PUC-grandchild-one", "t", oracle_env1))()
local oracle_outer2a = assert(load(oracle_multi_source, "=PUC-grandchild-two", "t", oracle_env2))()
local oracle_add1, oracle_read1 = oracle_outer1a(10, 1)
local oracle_add1b, oracle_read1b = oracle_outer1a(100, 4)
local oracle_add2, oracle_read2 = oracle_outer1b(50, 3)
local oracle_add3, oracle_read3 = oracle_outer2a(20, 2)
assert(oracle_read1() == 5 and select(2, oracle_read1()) == 10 and select(3, oracle_read1()) == 2 and
  oracle_add1(2) == 7 and select(2, oracle_read1b()) == 100 and oracle_read2() == 3 and
  oracle_read3() == 2 and oracle_add1b(1) == 8 and oracle_add2(2) == 5 and oracle_add3(3) == 5,
  "PUC Lua 5.4.9 multilevel closure oracle mismatch")
local phase = os.clock()
local ok, err = pcall(function()
  if not T.readfile(cli) then
    compile_project(assert(T.readfile(cli_source)), "@" .. cli_source, cli, "strict")
  end
end)
if not ok then report(false, "build native frontend CLI", tostring(err):gsub("\n.*$", "")); os.exit(1) end
elapsed("native frontend build", phase)

local arch_probe = io.popen("uname -m 2>/dev/null")
local machine = os.getenv("LUANC_IR_TARGET") or (arch_probe and arch_probe:read("*l")) or "x86_64"
if arch_probe then arch_probe:close() end
local fast_target
if machine == "aarch64" or machine == "arm64" then fast_target = "arm64"
elseif machine == "x86_64" or machine == "amd64" then fast_target = "x64"
else error("unsupported fast frontend target " .. tostring(machine)) end
local fast_source = srcdir .. "/luanc/backend/" .. fast_target .. "/fastlib.lua"
io.write("target  " .. machine .. " / " .. fast_target .. " fastlib\n")
local timeout = os.getenv("LUANC_IR_BUILD_TIMEOUT") or "180"
local cmd = table.concat({ "timeout " .. T.shquote(timeout), "env -u LUANC_GCSTRESS",
  "XDG_CACHE_HOME=" .. T.shquote(work .. "/cachehome"),
  "LUANC_RUNTIME_DIR=" .. T.shquote(runtime), T.shquote(cli), "compile", T.shquote(fast_source),
  "--root", T.shquote(srcdir), "--aot=dynamic", "--emit=dynamic", "-O0", "-o", T.shquote(fastlib) }, " ")
local built, why = true, 0
phase = os.clock()
if not T.readfile(fastlib) then
  built, why = T.run(cmd .. " >" .. T.shquote(work .. "/fast.out") .. " 2>" .. T.shquote(work .. "/fast.err"))
end
if not built then report(false, "prebuild embedded fast frontend", T.readfile(work .. "/fast.err") or tostring(why)); os.exit(1) end
elapsed("embedded fast frontend build", phase)

local source = [[
if os.getenv("LUANC_TIERED_BENCH") == "1" then
  local scenarios = {
    tiny = { source = "return 19 + 23", expected = 42 },
    loop = {
      source = "local n=64; local checksum=0; for i=1,n do checksum=(checksum+(i%997)*(i%97))%1000000007 end; return checksum",
      expected = 89440,
    },
  }
  local scenario_name = os.getenv("LUANC_TIERED_SCENARIO") or "tiny"
  if scenario_name == "game" then
    local game_source = assert(os.getenv("LUANC_GAME_SOURCE"), "game workload source missing")
    local policy = os.getenv("LUANC_LOAD_POLICY") or "native"
    local frame_count, repetitions, warmup = 1000, 100, 5
    local started = os.clock()
    local game_chunk = assert(load(game_source, "=representative-game-loop", "t", {}))
    local game_run = game_chunk()
    local cold_load = os.clock() - started
    assert(debug.getinfo(game_chunk).what == "C" and debug.getinfo(game_run).what == "C",
      "game workload did not run through generated C closures")
    local tier_name = debug.getupvalue(game_chunk, 5)
    assert(tier_name == nil, "effectful game script unexpectedly entered the native JIT tier")
    local function summary(values)
      local fields = {}
      for i = 1, values.n do fields[i] = tostring(values[i]) end
      return table.concat(fields, ":")
    end
    local expected = "1000:2500:500:250500:250:250:750:1000"
    started = os.clock()
    local first = summary(table.pack(game_run(frame_count)))
    local cold_first_run = os.clock() - started
    assert(first == expected, "cold representative game result differs: " .. first)
    for _ = 1, warmup do
      assert(summary(table.pack(game_run(frame_count))) == expected,
        "representative game warmup result differs")
    end
    started = os.clock()
    for _ = 1, repetitions do
      assert(summary(table.pack(game_run(frame_count))) == expected,
        "representative game measured result differs")
    end
    local warm = os.clock() - started
    local fallback = policy == "jit" and "IR-ineligible" or "not-applicable"
    print(string.format(
      "LUANC_GAME_BENCH policy=%s cold_load_us=%.3f cold_first_run_us=%.3f warm_frames_per_sec=%.3f warmup_runs=%d measured_runs=%d frames_per_run=%d measured_frames=%d result=%s promotion_count=0 fallback=%s",
      policy, cold_load * 1000000, cold_first_run * 1000000,
      repetitions * frame_count / math.max(warm, 0.000001), warmup,
      repetitions, frame_count, repetitions * frame_count, expected, fallback))
    return
  end
  if scenario_name == "mixed-game" then
    local helper_source = assert(os.getenv("LUANC_MIXED_HELPER_SOURCE"), "mixed helper source missing")
    local outer_source = assert(os.getenv("LUANC_MIXED_OUTER_SOURCE"), "mixed outer source missing")
    local expected = assert(os.getenv("LUANC_MIXED_EXPECTED"), "mixed PUC result missing")
    local expected_trace = assert(os.getenv("LUANC_MIXED_TRACE"), "mixed PUC trace missing")
    local policy = os.getenv("LUANC_LOAD_POLICY") or "native"
    local events = {
      { id = 1, speed = 2, mass = 1 },
      { id = 2, speed = 3, mass = 2 },
      { id = 3, speed = 4, mass = 1 },
    }
    local state = { frames = 0, score = 0, order = 0 }
    local env = { state = state }
    local started = os.clock()
    local physics = assert(load(helper_source, "=mixed-game-physics-helper", "t", env))
    env.physics = physics
    local outer = assert(load(outer_source, "=mixed-game-event-script", "t", env))
    local cold_load = os.clock() - started
    assert(debug.getinfo(physics).what == "C" and debug.getinfo(outer).what == "C",
      "mixed game chunks did not use generated C closures")
    local outer_tier = debug.getupvalue(outer, 5)
    assert(outer_tier ~= "jit", "effectful event script entered the JIT tier")
    local trace = {}
    for frame = 1, 3 do
      env.event = events[(frame - 1) % #events + 1]
      local result = table.pack(outer())
      local points = env.event.speed * env.event.speed + env.event.mass * 3
      assert(result.n == 3 and result[1] == frame and result[2] == state.score and
        result[3] == points, "mixed game cold event result diverged from Lua")
      trace[#trace + 1] = table.concat({ tostring(result[1]), tostring(result[2]),
        tostring(result[3]) }, ":")
      if policy == "jit" and frame < 3 then
        local tier_name, target = debug.getupvalue(physics, 5)
        assert(tier_name == "jit" and target == nil,
          "numeric helper promoted before its third successful call")
      end
    end
    local trace_summary = table.concat(trace, ";")
    assert(trace_summary == expected_trace, "mixed game cold event order or values diverged from PUC")
    local promotion_count, promoted_after_call, native_target = 0, 0, nil
    if policy == "jit" then
      local tier_name, target = debug.getupvalue(physics, 5)
      local call_name, call_count = debug.getupvalue(physics, 6)
      assert(tier_name == "jit" and type(target) == "function" and
        call_name == "calls" and call_count == 3,
        "numeric helper did not promote to native after exactly three calls")
      promotion_count, promoted_after_call, native_target = 1, call_count, target
    else
      local tier_name = debug.getupvalue(physics, 5)
      assert(tier_name ~= "jit", "interpreter-only numeric helper unexpectedly has a JIT tier")
    end
    do
      local extra = { [1] = 9, [3] = 11 }
      local expanded = table.pack(physics(5, 4, table.unpack(extra, 1, 18)))
      assert(expanded.n == 1 and expanded[1] == 37,
        "numeric helper mishandled extra or nil-hole arguments")
    end
    state.frames, state.score, state.order = 0, 0, 0
    local function run_events(count)
      for frame = 1, count do
        env.event = events[(frame - 1) % #events + 1]
        local result = table.pack(outer())
        local points = env.event.speed * env.event.speed + env.event.mass * 3
        assert(result.n == 3 and result[1] == frame and result[2] == state.score and
          result[3] == points, "mixed game repeated event diverged from Lua")
      end
    end
    run_events(3000)
    state.frames, state.score, state.order = 0, 0, 0
    local measured_frames = 100000
    started = os.clock()
    run_events(measured_frames)
    local warm = os.clock() - started
    local summary = table.concat({ tostring(state.frames), tostring(state.score),
      tostring(state.order), trace_summary }, ":")
    assert(summary == expected, "mixed game final state differs from PUC: " .. summary)
    local direct_rate, direct_sum = 0, 0
    if native_target then
      started = os.clock()
      for frame = 1, measured_frames do
        local event = events[(frame - 1) % #events + 1]
        direct_sum = direct_sum + native_target(event.speed, event.mass)
      end
      direct_rate = measured_frames / math.max(os.clock() - started, 0.000001)
      assert(direct_sum == 1366660, "promoted numeric target changed the PUC sum")
    end
    print(string.format(
      "LUANC_MIXED_GAME policy=%s cold_load_us=%.3f warm_frames_per_sec=%.3f measured_frames=%d result=%s helper_promotion_count=%d helper_promoted_after_call=%d outer_promotion_count=0 direct_native_calls_per_sec=%.3f",
      policy, cold_load * 1000000, measured_frames / math.max(warm, 0.000001),
      measured_frames, summary, promotion_count, promoted_after_call, direct_rate))
    return
  end
  local scenario = assert(scenarios[scenario_name], "unknown tiered benchmark scenario")
  -- Keep this dynamic. A literal load() is rewritten by the compiler's
  -- static-load pass and would skip the runtime policy under measurement.
  local loaded_source = scenario.source
  local started = os.clock()
  local fn = assert(load(loaded_source, "=tiered-bench-" .. scenario_name, "t", {}))
  local cold_load = os.clock() - started
  local timings = {}
  local value
  for i = 1, 3 do
    started = os.clock()
    value = fn()
    timings[i] = os.clock() - started
  end
  local iterations = 100000
  started = os.clock()
  local sum = 0
  for i = 1, iterations do sum = sum + fn() end
  local warm = os.clock() - started
  assert(value == scenario.expected and sum == scenario.expected * iterations)
  local direct_rate = 0
  local promotion_count, promoted_after_call = 0, 0
  if os.getenv("LUANC_LOAD_POLICY") == "jit" then
    local tier_name, target = debug.getupvalue(fn, 5)
    assert(tier_name == "jit" and type(target) == "function",
      "JIT benchmark did not dispatch through its promoted native target")
    promotion_count, promoted_after_call = 1, 3
    started = os.clock()
    local direct_sum = 0
    for i = 1, iterations do direct_sum = direct_sum + target() end
    local direct_warm = os.clock() - started
    assert(direct_sum == scenario.expected * iterations)
    direct_rate = iterations / math.max(direct_warm, 0.000001)
  end
  print(string.format(
    "LUANC_TIERED_BENCH scenario=%s policy=%s cold_load_us=%.3f call1_us=%.3f call2_us=%.3f call3_us=%.3f warm_calls_per_sec=%.3f direct_native_calls_per_sec=%.3f iterations=%d result=%d promotion_count=%d promoted_after_call=%d",
    scenario_name, os.getenv("LUANC_LOAD_POLICY") or "native", cold_load * 1000000,
    timings[1] * 1000000, timings[2] * 1000000, timings[3] * 1000000,
    iterations / math.max(warm, 0.000001), direct_rate, iterations, value,
    promotion_count, promoted_after_call))
  return
end
local env1, env2 = { VALUE = 2 }, { VALUE = 5 }
local project_requests = tonumber(os.getenv("LUANC_IR_PROJECT_REQUESTS") or "25") or 25
local src = assert(os.getenv("LUANC_IR_TEST_SOURCE"), "generated-host test source was not provided dynamically")
local function runtime_load(code, name, mode, env)
  return load(code, name, mode, env)
end
-- Standalone regression mode lets closure/rooting checks run under forced GC
-- without first loading the much larger indexed-document module.
if os.getenv("LUANC_IR_NESTED_ONLY") == "1" then
  local factory_chunk = assert(runtime_load(
    "local function make(seed) local total=seed; return function(delta) total=total+delta; return total end end; return make",
    "=nested-factory", "t", {}))
  assert(debug.getinfo(factory_chunk).what == "C", "nested-only factory chunk is not an interpreter closure")
  local make = factory_chunk()
  assert(debug.getinfo(make).what == "C", "escaping factory closure is not an interpreter closure")
  local left, right = make(10), make(30)
  assert(debug.getinfo(left).what == "C" and debug.getinfo(right).what == "C",
    "escaping child closures are not interpreter closures")
  for _, closure in ipairs({ factory_chunk, make, left, right }) do
    assert(debug.getupvalue(closure, 5) == nil,
      "nested closure unexpectedly promoted to the native JIT tier")
  end
  collectgarbage("collect")
  local values = table.pack(left(2), right(5), left(3))
  local summary = table.concat({tostring(values[1]), tostring(values[2]), tostring(values[3])}, ":")
  assert(summary == "12:35:15", "nested-only closure trace differs: " .. summary)
  print("LNC_NESTED_ONLY policy=" .. tostring(os.getenv("LUANC_LOAD_POLICY") or "interpreter") ..
    " forced_gc=" .. tostring(os.getenv("LUANC_GCSTRESS") == "1") ..
    " closures=C values=" .. summary .. " promotion=none")
  io.stdout:flush()
  return
end
do
  if os.getenv("LUANC_IR_RUN_GCSTRESS") == "1" then
    local document_path = assert(os.getenv("LUANC_IR_DOCUMENT_SOURCE"),
      "indexed document source path was not passed to generated host")
    local file = assert(io.open(document_path, "rb"))
    local source = file:read("*a")
    file:close()
    local chunk, err = runtime_load(source, "@termlib/document_indexed.lua", "t", _G)
    assert(chunk, err)
    assert(debug.getinfo(chunk).what == "C", "indexed document stress module is not interpreter-loaded")
    local module = chunk()
    local trace_path = assert(os.getenv("LUANC_IR_DOCUMENT_TRACE_SOURCE"))
    file = assert(io.open(trace_path, "rb"))
    local trace_source = file:read("*a")
    file:close()
    local old_document = DOC_DOCUMENT
    DOC_DOCUMENT = module
    local trace_chunk = assert(runtime_load(trace_source, "@ir_document_indexed_trace.lua", "t", _G))
    assert(debug.getinfo(trace_chunk).what == "C", "indexed document stress trace is not interpreter-loaded")
    local trace = trace_chunk()
    assert(debug.getinfo(trace).what == "C", "indexed document stress function is not interpreter-loaded")
    local summary = trace(1)
    DOC_DOCUMENT = old_document
    assert(summary == os.getenv("LUANC_IR_DOCUMENT_STRESS_EXPECTED"),
      "indexed document forced-GC trace differs from PUC: " .. tostring(summary))
    print("LNC_DOCUMENT_INDEXED_STRESS policy=" .. tostring(os.getenv("LUANC_LOAD_POLICY") or "interpreter") ..
      " " .. summary .. " persistent=1 checkpoints=2 gc=explicit+forced module=C trace=C")
  else
  local document_path = assert(os.getenv("LUANC_IR_DOCUMENT_SOURCE"),
    "indexed document source path was not passed to generated host")
  local file = assert(io.open(document_path, "rb"))
  local source = file:read("*a")
  file:close()
  local chunk, err = runtime_load(source, "@termlib/document_indexed.lua", "t", _G)
  assert(chunk, err)
  assert(debug.getinfo(chunk).what == "C",
    "indexed document module did not load as an interpreter closure")
  local module = chunk()
  local trace_path = assert(os.getenv("LUANC_IR_DOCUMENT_TRACE_SOURCE"),
    "indexed document trace path was not passed to generated host")
  file = assert(io.open(trace_path, "rb"))
  local trace_source = file:read("*a")
  file:close()
  local old_document = DOC_DOCUMENT
  DOC_DOCUMENT = module
  local trace_chunk = assert(runtime_load(trace_source, "@ir_document_indexed_trace.lua", "t", _G))
  assert(debug.getinfo(trace_chunk).what == "C",
    "indexed document trace chunk did not load as an interpreter closure")
  local trace = trace_chunk()
  assert(type(trace) == "function" and debug.getinfo(trace).what == "C",
    "indexed document trace function did not remain an interpreter closure")
  local summary = trace(3)
  DOC_DOCUMENT = old_document
  assert(summary == os.getenv("LUANC_IR_DOCUMENT_EXPECTED"),
    "indexed document interpreter trace differs from PUC: " .. tostring(summary))
  print("LNC_DOCUMENT_INDEXED_RESULT policy=" ..
    tostring(os.getenv("LUANC_LOAD_POLICY") or "interpreter") .. " " .. summary ..
    " module=C trace=C")
  end
  file = assert(io.open(os.getenv("LUANC_IR_CLOSE_SOURCE"), "rb"))
  local close_source = file:read("*a")
  file:close()
  local close_chunk = assert(runtime_load(close_source, "@ir_len_for_close.lua", "t", _G))
  assert(debug.getinfo(close_chunk).what == "C",
    "LEN/FOR/CLOSE regression did not load as an interpreter closure")
  local a, b, c, d = close_chunk()
  local close_summary = table.concat({ tostring(a), tostring(b), tostring(c), tostring(d) }, ":")
  assert(close_summary == os.getenv("LUANC_IR_CLOSE_EXPECTED"),
    "LEN/FOR/CLOSE interpreter result differs from PUC: " .. close_summary)
  print("LNC_LEN_FOR_CLOSE_RESULT policy=" .. tostring(os.getenv("LUANC_LOAD_POLICY") or "interpreter") ..
    " values=" .. close_summary .. " closure=C")
end
do
local project_path = os.getenv("LUANC_IR_PROJECT_SOURCE")
if project_path and project_path ~= "" then
  local file = assert(io.open(project_path, "rb"))
  local project_source = file:read("*a")
  file:close()
  local project_env = { print = function() end, setmetatable = setmetatable }
  local project_load_started = os.clock()
  if os.getenv("LUANC_IR_TRACE_JIT_REJECTIONS") == "1" then
    io.stderr:write("LNC_JIT_SCOPE_BEGIN LuaWebFramework/request.lua\n")
  end
  local project_loader, project_error = runtime_load(project_source,
    "@LuaWebFramework/request.lua", "t", project_env)
  if os.getenv("LUANC_IR_TRACE_JIT_REJECTIONS") == "1" then
    io.stderr:write("LNC_JIT_SCOPE_END LuaWebFramework/request.lua\n")
  end
  assert(project_loader, project_error)
  assert(debug.getinfo(project_loader).what == "C",
    "LuaWebFramework request module did not use the IR interpreter")
  local project_module = project_loader()
  local project_load_ms = (os.clock() - project_load_started) * 1000
  local checksum = 0
  local project_started = os.clock()
  for i = 1, project_requests do
    local path = "/asset/" .. tostring(i % 257) .. ".html"
    local lines = {
      "GET " .. path .. " HTTP/1.1",
      "Host: example.test",
      "Accept: text/html,application/xhtml+xml",
      "User-Agent: LuaWebFramework-bench/1",
      "Connection: close",
      "X-Request-Id: " .. tostring(i),
      "X-Route-Bucket: " .. tostring(i % 17),
      "",
    }
    local index, client = 0, {}
    function client:receive(pattern)
      assert(pattern == "*l")
      index = index + 1
      return lines[index]
    end
    local request = project_module.get_request(client)
    assert(request.req.method == "GET" and request.req.path == path and request.req.protocol == "HTTP/1.1" and
      request.headers.Host == "example.test")
    checksum = checksum + #request.req.path + #request.req.method + #request.req.protocol +
      #request.headers.Host + #request.headers["X-Request-Id"] +
      #request.headers["X-Route-Bucket"]
  end
  local project_elapsed = math.max(os.clock() - project_started, 0.000001)
  local summary = "requests=" .. tostring(project_requests) .. ";checksum=" .. tostring(checksum)
  assert(summary == os.getenv("LUANC_IR_PROJECT_EXPECTED"),
    "LuaWebFramework request parser output differs from the PUC oracle: " .. summary)
  local policy = os.getenv("LUANC_LOAD_POLICY") or "interpreter"
  local tier_name, tier_target = debug.getupvalue(project_loader, 5)
  if policy == "jit" then
    assert(tier_name == nil and tier_target == nil,
      "request module was not rejected from native JIT eligibility at load")
  end
  print(string.format("LNC_OWNER_PROJECT_RESULT policy=%s %s load_ms=%.3f run_ms=%.3f requests_per_sec=%.0f closure=C promotion=%s",
    policy, summary, project_load_ms, project_elapsed * 1000,
    project_requests / project_elapsed, tostring(type(tier_target) == "function")))
end
end
local f1, e1 = runtime_load(src, "=runtime-ir-one", "t", env1)
assert(f1, e1)
assert(debug.getinfo(f1).what == "C", "opt-in load did not return the experimental IR closure: " .. tostring(debug.getinfo(f1).what))
do
local not_ir = assert(runtime_load("return not false", "=runtime-ir-not", "t", {}))
assert(debug.getinfo(not_ir).what == "C" and not_ir() == true,
  "basic Lua NOT opcode did not run as an interpreted closure")
assert(assert(runtime_load("return not nil", "=runtime-ir-not-nil", "t", {}))() == true and
  assert(runtime_load("return not 0", "=runtime-ir-not-zero", "t", {}))() == false and
  assert(runtime_load("return not ''", "=runtime-ir-not-string", "t", {}))() == false,
  "interpreter NOT did not match Lua truthiness")
print("OK interpreted NOT matches Lua truthiness for false, nil, zero, and empty string")
local concat_source = [=[return "v=" .. 42 .. ":" .. 2.5]=]
local concat_oracle = assert(load(concat_source, "=PUC-concat-coercion", "t", {}))()
local concat_env = {}
local concat_ir = assert(runtime_load(concat_source, "=runtime-ir-concat-coercion", "t", concat_env))
assert(debug.getinfo(concat_ir).what == "C" and concat_ir() == concat_oracle and
  concat_oracle == "v=42:2.5", "interpreter CONCAT string/number conversion differed from PUC")
local concat_order = {}
local function concat_operand(tag)
  return setmetatable({}, { __concat = function(_, right)
    concat_order[#concat_order + 1] = tag
    return tag .. (type(right) == "table" and "" or tostring(right))
  end })
end
local concat_assoc_env = { A = concat_operand("A"), B = concat_operand("B"), C = concat_operand("C") }
local concat_assoc = assert(runtime_load("return A .. B .. C", "=runtime-ir-concat-assoc", "t", concat_assoc_env))
local concat_assoc_result = concat_assoc()
assert(concat_assoc_result == "AB" and table.concat(concat_order, ",") == "B,A",
  "interpreter CONCAT changed Lua's right-associative metamethod order: result=" ..
  tostring(concat_assoc_result) .. " calls=" .. table.concat(concat_order, ","))
local concat_eval_source = "return operand('A') .. operand('B') .. operand('C')"
local function make_concat_eval_env()
  local trace = {}
  local env = { setmetatable = setmetatable }
  env.operand = function(tag)
    trace[#trace + 1] = "eval:" .. tag
    return setmetatable({}, { __concat = function(_, right)
      trace[#trace + 1] = "concat:" .. tag
      return tag .. (type(right) == "table" and "" or tostring(right))
    end })
  end
  return env, trace
end
local concat_puc_env, concat_puc_trace = make_concat_eval_env()
local concat_ir_env, concat_ir_trace = make_concat_eval_env()
local concat_puc_fn = assert(load(concat_eval_source, "=PUC-concat-evaluation-order", "t", concat_puc_env))
local concat_ir_fn = assert(runtime_load(concat_eval_source,
  "=runtime-ir-concat-evaluation-order", "t", concat_ir_env))
local concat_puc_result, concat_ir_result = concat_puc_fn(), concat_ir_fn()
assert(debug.getinfo(concat_ir_fn).what == "C" and concat_ir_result == concat_puc_result and
  table.concat(concat_ir_trace, ",") == table.concat(concat_puc_trace, ",") and
  table.concat(concat_ir_trace, ",") == "eval:A,eval:B,eval:C,concat:B,concat:A",
  "interpreter CONCAT changed operand evaluation or metamethod order: " ..
  table.concat(concat_ir_trace, ","))
local concat_failure_env = { fail = true, calls = 0 }
concat_failure_env.left = setmetatable({}, { __concat = function()
  concat_failure_env.calls = concat_failure_env.calls + 1
  if concat_failure_env.fail then error("concat callback failure") end
  return "recovered"
end })
local concat_failure = assert(runtime_load("return left .. 'right'",
  "=runtime-ir-concat-error", "t", concat_failure_env))
local concat_ok, concat_error = pcall(concat_failure)
assert(not concat_ok and tostring(concat_error):find("concat callback failure", 1, true) and
  concat_failure_env.calls == 1, "interpreter CONCAT did not propagate a metamethod error")
concat_failure_env.fail = false
assert(concat_failure() == "recovered" and concat_failure_env.calls == 2,
  "interpreter CONCAT did not recover after a protected metamethod error")
local concat_alloc = assert(runtime_load("return ('prefix-' .. VALUE) .. '-suffix'",
  "=runtime-ir-concat-allocation", "t", { VALUE = string.rep("x", 256) }))
for _ = 1, 80 do
  local value = concat_alloc()
  assert(#value == 270 and value:sub(1, 7) == "prefix-" and value:sub(-7) == "-suffix")
end
collectgarbage("collect")
assert(concat_alloc():sub(-7) == "-suffix", "interpreter CONCAT result did not survive collection")
print("OK interpreted CONCAT matches PUC for coercion, operand evaluation, metamethod order, errors, and GC")
local tail_return_source = [=[
local function values(a, b) return a, b, nil end
local function empty() return end
if MODE == 1 then return values(5, 6) end
if MODE == 2 then return (values(5, 6)) end
return empty()
]=]
local tail_env = { MODE = 1 }
local tail_return = assert(runtime_load(tail_return_source, "=runtime-ir-final-call", "t", tail_env))
local tail_values = table.pack(tail_return())
assert(debug.getinfo(tail_return).what == "C" and tail_values.n == 3 and
  tail_values[1] == 5 and tail_values[2] == 6 and tail_values[3] == nil,
  "bounded final call did not forward actual results and trailing nil")
tail_env.MODE = 2
local tail_one = table.pack(tail_return())
assert(tail_one.n == 1 and tail_one[1] == 5,
  "parenthesized final call did not adjust to one result")
tail_env.MODE = 3
assert(table.pack(tail_return()).n == 0, "zero-result final call produced a value")
print("OK bounded final call forwards zero/multiple results and honors parentheses")
end
local validation_env = { SIDE = 0 }
local replaceable = assert(runtime_load("SIDE = SIDE + 1; return 73",
  "=runtime-ir-validation-cache", "t", validation_env))
local _, original_ir = debug.getupvalue(replaceable, 1)
assert(type(original_ir) == "string", "IR closure did not retain serialized code as its first upvalue")
debug.setupvalue(replaceable, 1, "not LNCIR1")
local replaced_ok, replaced_error = pcall(replaceable)
assert(not replaced_ok and type(replaced_error) == "string" and
  string.find(replaced_error, "invalid LNCIR1 program", 1, true) and validation_env.SIDE == 0,
  "replaced code upvalue bypassed validation")
debug.setupvalue(replaceable, 1, original_ir)
collectgarbage("collect")
assert(replaceable() == 73 and validation_env.SIDE == 1,
  "restored validated code did not execute after collection")
print("OK validated LNCIR cache rechecks replaced bytecode")
do
-- Both valid programs put their final environment key at constant index 1.
-- Reenter with ALT's bytes while the outer RESULT program is suspended.
local reentrant_env = { RESULT = "outer", ALT = "nested" }
local reentrant_outer = assert(runtime_load("CALLBACK(); return RESULT",
  "=runtime-ir-reentrant-outer", "t", reentrant_env))
local reentrant_inner = assert(runtime_load("return CALLBACK, ALT",
  "=runtime-ir-reentrant-inner", "t", reentrant_env))
local reentrant_error = assert(runtime_load("local ignored = ALT; FAIL()",
  "=runtime-ir-reentrant-error", "t", reentrant_env))
local _, outer_ir = debug.getupvalue(reentrant_outer, 1)
local _, inner_ir = debug.getupvalue(reentrant_inner, 1)
local _, error_ir = debug.getupvalue(reentrant_error, 1)
assert(type(outer_ir) == "string" and type(inner_ir) == "string" and type(error_ir) == "string")
reentrant_env.FAIL = function() error("nested replacement error") end
reentrant_env.CALLBACK = function()
  debug.setupvalue(reentrant_outer, 1, inner_ir)
  local nested_callback, nested_value = reentrant_outer()
  assert(nested_callback == reentrant_env.CALLBACK and nested_value == "nested")
  debug.setupvalue(reentrant_outer, 1, outer_ir)
  debug.setupvalue(reentrant_outer, 1, error_ir)
  local nested_ok, nested_error = pcall(reentrant_outer)
  assert(not nested_ok and tostring(nested_error):find("nested replacement error", 1, true))
  debug.setupvalue(reentrant_outer, 1, outer_ir)
  collectgarbage("collect")
end
local reentrant_result = reentrant_outer()
assert(reentrant_result == "outer",
  "nested bytecode replacement mixed the active evaluator's constant cache: " ..
  tostring(reentrant_result))
local reentrant_tier_name, reentrant_tier_target = debug.getupvalue(reentrant_outer, 5)
if reentrant_tier_name ~= nil then
  assert(reentrant_tier_name == "jit" and reentrant_tier_target == nil,
    "effectful reentrant closure did not start in the IR tier")
  assert(reentrant_outer() == "outer", "tiered reentrant closure changed its result")
  reentrant_tier_name, reentrant_tier_target = debug.getupvalue(reentrant_outer, 5)
  assert(reentrant_tier_name == "jit" and reentrant_tier_target == nil,
    "effectful reentrant closure unexpectedly promoted to native code")
end
print("OK reentrant valid-bytecode replacement keeps active constants isolated")
end
local f2, e2 = runtime_load(src, "=runtime-ir-two", "t", env2)
assert(f2, e2)
local vararg_source = string.sub("xSEEN = ID; return ID, ...", 2)
local vararg_env1, vararg_env2 = { ID = "one" }, { ID = "two" }
local vararg1, ve1 = load(vararg_source, "=runtime-ir-vararg-one", "t", vararg_env1)
local vararg2, ve2 = load(vararg_source, "=runtime-ir-vararg-two", "t", vararg_env2)
assert(vararg1, ve1); assert(vararg2, ve2)
assert(debug.getinfo(vararg1).what == "C" and debug.getinfo(vararg2).what == "C")
assert(debug.getupvalue(vararg1, 5) == nil and debug.getupvalue(vararg2, 5) == nil,
  "vararg forwarding must stay in the interpreter tier")
local vv1, vv2 = table.pack(vararg1(11, nil, 33)), table.pack(vararg2(7, nil, false))
assert(vv1.n == 4 and vv1[1] == "one" and vv1[2] == 11 and vv1[3] == nil and vv1[4] == 33)
assert(vv2.n == 4 and vv2[1] == "two" and vv2[2] == 7 and vv2[3] == nil and vv2[4] == false)
assert(vararg_env1.SEEN == "one" and vararg_env2.SEEN == "two")
local no_prefix = assert(load(string.sub("xreturn ...", 2), "=runtime-ir-vararg-empty", "t", {}))
assert(table.pack(no_prefix()).n == 0)
local vv_repeat = table.pack(vararg1("again", nil))
assert(vv_repeat.n == 3 and vv_repeat[1] == "one" and vv_repeat[2] == "again" and vv_repeat[3] == nil)
local fixed_vararg_source = string.sub(
  "xSEEN = ID; local a,b,c = ...; local first,last = find('gold coin','coin'); return ID, first, last, a, b, c, ...", 2)
local fixed_env1, fixed_env2 = { ID = "fixed-one", find = string.find }, { ID = "fixed-two", find = string.find }
local fixed1 = assert(load(fixed_vararg_source, "=runtime-ir-fixed-vararg-one", "t", fixed_env1))
local fixed2 = assert(load(fixed_vararg_source, "=runtime-ir-fixed-vararg-two", "t", fixed_env2))
assert(debug.getupvalue(fixed1, 5) == nil and debug.getupvalue(fixed2, 5) == nil,
  "vararg-dependent chunk must remain interpreted under JIT policy")
local fv1, fv2 = table.pack(fixed1(11, nil, 33, "extra")), table.pack(fixed2("only"))
assert(fv1.n == 10 and fv1[1] == "fixed-one" and fv1[2] == 6 and fv1[3] == 9 and
  fv1[4] == 11 and fv1[5] == nil and fv1[6] == 33 and fv1[7] == 11 and
  fv1[8] == nil and fv1[9] == 33 and fv1[10] == "extra" and fixed_env1.SEEN == "fixed-one")
assert(fv2.n == 7 and fv2[1] == "fixed-two" and fv2[2] == 6 and fv2[3] == 9 and
  fv2[4] == "only" and fv2[5] == nil and fv2[6] == nil and fv2[7] == "only" and
  fixed_env2.SEEN == "fixed-two")
local fv_empty = table.pack(fixed1())
assert(fv_empty.n == 6 and fv_empty[1] == "fixed-one" and fv_empty[4] == nil and
  fv_empty[5] == nil and fv_empty[6] == nil)
local non_tail_vararg_env = { select = select }
local non_tail_vararg = assert(load(string.sub("xSIDE = true; local count = select('#', ...); return count", 2),
  "=runtime-ir-vararg-call", "t", non_tail_vararg_env))
assert(debug.getinfo(non_tail_vararg).what == "C" and not non_tail_vararg_env.SIDE and
  non_tail_vararg(11, nil) == 2 and non_tail_vararg_env.SIDE == true,
  "non-tail open-vararg call did not preserve actual argument count and deferred effects")
local a, b = f1()
assert(a == 9 and b == -3002399751580331 and env1.ANSWER == 3)
local c, d = f2()
assert(c == 7 and d == -3002399751580331 and env2.ANSWER == 6)
assert(select(1, f1()) == 9 and env1.ANSWER == 3)
local table_src = "local t = { score = VALUE }; t.extra = VALUE * 2; t[1] = t.score + t.extra; return t.score, t.extra, t[1]"
local t1 = assert(load(table_src, "=runtime-ir-table-one", "t", env1))
local t2 = assert(load(table_src, "=runtime-ir-table-two", "t", env2))
assert(debug.getupvalue(t1, 5) == nil,
  "effectful table chunk escaped the IR-only JIT eligibility gate")
local s1, e1, i1 = t1()
local s2, e2, i2 = t2()
assert(s1 == 2 and e1 == 4 and i1 == 6)
assert(s2 == 5 and e2 == 10 and i2 == 15)
local function open_table_list_tests()
local open_table_list_source = [=[
local function mark()
  SIDE = SIDE * 10 + 1
  return "marked"
end
local function inner()
  SIDE = SIDE * 10 + 2
  return SHARED, "kept", nil, {}, nil
end
local t = { tag = mark(), "prefix", inner() }
return t[1], t[2], t[3], t[4], t[5], t[6], t.tag, SIDE, t[2] == SHARED
]=]
local open_list_env1, open_list_env2 = { SIDE = 0, SHARED = {} }, { SIDE = 0, SHARED = {} }
local open_table_list1 = assert(runtime_load(open_table_list_source,
  "=runtime-ir-open-table-list-one", "t", open_list_env1))
local open_table_list2 = assert(runtime_load(open_table_list_source,
  "=runtime-ir-open-table-list-two", "t", open_list_env2))
assert(debug.getinfo(open_table_list1).what == "C" and debug.getinfo(open_table_list2).what == "C" and
  open_list_env1.SIDE == 0 and open_list_env2.SIDE == 0,
  "open table-list source did not load as isolated interpreter closures")
local list_values1, list_values2 = table.pack(open_table_list1()), table.pack(open_table_list2())
assert(list_values1.n == 9 and list_values1[1] == "prefix" and
  list_values1[2] == open_list_env1.SHARED and list_values1[3] == "kept" and
  list_values1[4] == nil and type(list_values1[5]) == "table" and list_values1[6] == nil and
  list_values1[7] == "marked" and list_values1[8] == 12 and list_values1[9] == true and
  list_values2.n == 9 and list_values2[2] == open_list_env2.SHARED and
  list_values2[5] ~= list_values1[5] and open_list_env1.SIDE == 12 and open_list_env2.SIDE == 12,
  "open final table-list call lost values, holes, keyed fields, or state isolation")
local parenthesized_list = assert(runtime_load([=[
  local function inner() return "one", "two" end
  local t = { "prefix", (inner()) }
  return t[1], t[2], t[3]
]=], "=runtime-ir-parenthesized-table-list", "t", {}))
local parenthesized_list_values = table.pack(parenthesized_list())
assert(debug.getinfo(parenthesized_list).what == "C" and
  parenthesized_list_values.n == 3 and
  parenthesized_list_values[1] == "prefix" and parenthesized_list_values[2] == "one" and
  parenthesized_list_values[3] == nil,
  "parenthesized table-list call did not truncate to one result")
local zero_list = assert(runtime_load([=[
  local function none() return end
  local t = { "prefix", none() }
  return t[1], t[2]
]=], "=runtime-ir-zero-table-list", "t", {}))
local zero_list_values = table.pack(zero_list())
assert(debug.getinfo(zero_list).what == "C" and zero_list_values.n == 2 and
  zero_list_values[1] == "prefix" and zero_list_values[2] == nil,
  "zero-result table-list call changed the fixed prefix")
local list16_parts = { "local function inner() return " }
for i = 1, 16 do list16_parts[#list16_parts + 1] = tostring(i) .. (i < 16 and "," or "") end
list16_parts[#list16_parts + 1] = "; end; local t={ 'prefix', inner() }; return t[2],t[17]"
local list16 = assert(runtime_load(table.concat(list16_parts),
  "=runtime-ir-open-table-list-16", "t", {}))
local list16_values = table.pack(list16())
assert(debug.getinfo(list16).what == "C" and list16_values.n == 2 and
  list16_values[1] == 1 and list16_values[2] == 16,
  "table-list 16-result boundary failed")
local wide_items = {}
for i = 1, 96 do
  if i == 11 or i == 22 or i == 96 then wide_items[i] = "nil"
  elseif i == 64 then wide_items[i] = "SHARED"
  elseif i == 95 then wide_items[i] = "'tail-value'"
  else wide_items[i] = tostring(i) end
end
local wide_values_source = table.concat(wide_items, ",")
local wide_return_source = "local function inner() return " .. wide_values_source ..
  " end; return 'prefix', inner()"
local wide_return_env1, wide_return_env2 = { SHARED = {} }, { SHARED = {} }
local wide_return_puc = assert(load(wide_return_source, "=puc-ir-wide-open-return", "t", wide_return_env1))
local wide_return_ir = assert(runtime_load(wide_return_source,
  "=runtime-ir-wide-open-return", "t", wide_return_env2))
local wide_return_ref = table.pack(wide_return_puc())
local wide_return_actual = table.pack(wide_return_ir())
assert(debug.getinfo(wide_return_ir).what == "C" and wide_return_ref.n == 97 and
  wide_return_actual.n == wide_return_ref.n and wide_return_actual[1] == "prefix" and
  wide_return_actual[12] == nil and wide_return_actual[23] == nil and
  wide_return_actual[65] == wide_return_env2.SHARED and wide_return_actual[96] == "tail-value" and
  wide_return_actual[97] == nil,
  "runtime-sized CALLTOP/RETURN_TOP lost >16 results, holes, trailing nil, or identity")
for i = 1, wide_return_ref.n do
  local expected = wide_return_ref[i]
  if i == 65 then expected = wide_return_env2.SHARED end
  assert(wide_return_actual[i] == expected, "wide open return differs from PUC at result " .. i)
end
local wide_table_source = "local function inner() return " .. wide_values_source ..
  " end; return { 'prefix', inner() }"
local wide_table_ir = assert(runtime_load(wide_table_source,
  "=runtime-ir-wide-table-list", "t", { SHARED = wide_return_env2.SHARED }))
local wide_table_actual = wide_table_ir()
assert(debug.getinfo(wide_table_ir).what == "C" and wide_table_actual[1] == "prefix" and
  wide_table_actual[12] == nil and wide_table_actual[23] == nil and
  wide_table_actual[65] == wide_return_env2.SHARED and wide_table_actual[96] == "tail-value" and
  wide_table_actual[97] == nil,
  "runtime-sized SETLISTCALL lost >16 values, nil holes, trailing nil, or identity")
local wide_forward_env = {
  SHARED = wide_return_env2.SHARED,
  forward = function(...) return table.pack(...) end,
}
local wide_forward_source = "local function inner() return " .. wide_values_source ..
  " end; return forward('prefix', inner())"
local wide_forward_puc = assert(load(wide_forward_source, "=puc-ir-wide-open-call", "t", wide_forward_env))
local wide_forward_ir = assert(runtime_load(wide_forward_source,
  "=runtime-ir-wide-open-call", "t", wide_forward_env))
local wide_forward_ref = wide_forward_puc()
local wide_forward_actual = wide_forward_ir()
assert(debug.getinfo(wide_forward_ir).what == "C" and wide_forward_ref.n == 97 and
  wide_forward_actual.n == wide_forward_ref.n and wide_forward_actual[1] == "prefix" and
  wide_forward_actual[12] == nil and wide_forward_actual[23] == nil and
  wide_forward_actual[65] == wide_forward_env.SHARED and wide_forward_actual[96] == "tail-value" and
  wide_forward_actual[97] == nil,
  "runtime-sized CALLTAIL lost >16 arguments, nil holes, trailing nil, or identity")
print("OK runtime-sized ordinary call results: 96 values through return, table, and nested call")
local overflow_list_env = { SIDE = 0 }
local overflow_list = assert(runtime_load([=[
  local function inner()
    SIDE = SIDE + 1
    return 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
  end
  local t = { "prefix", inner() }
  return t[1], t[18]
]=], "=runtime-ir-open-table-list-wide", "t", overflow_list_env))
local wide_list_prefix, wide_list_last = overflow_list()
assert(debug.getinfo(overflow_list).what == "C" and wide_list_prefix == "prefix" and
  wide_list_last == 17 and overflow_list_env.SIDE == 1 and
  list_values1.n == 9 and list_values1[2] == open_list_env1.SHARED,
  "17-result table-list did not execute or damaged prior interpreter state")
local list_recovery = table.pack(open_table_list1())
assert(list_recovery.n == 9 and open_list_env1.SIDE == 1212 and list_recovery[2] == open_list_env1.SHARED,
  "wide table-list call damaged a later nested interpreter call")
end
open_table_list_tests()
do
local vararg_table_list_source = [=[
return function(...)
  local function mark() SIDE = SIDE * 10 + 1; return "marked" end
  local t = { tag = mark(), "prefix", ... }
  return t[1], t[2], t[3], t[4], t[5], t[6], t.tag, SIDE, t[2] == SHARED
end
]=]
local vararg_table_list_env = { SIDE = 0, SHARED = {} }
local vararg_table_list_factory1 = assert(runtime_load(vararg_table_list_source,
  "=runtime-ir-open-vararg-table-list-one", "t", vararg_table_list_env))
local vararg_table_list_env2 = { SIDE = 0, SHARED = {} }
local vararg_table_list_factory2 = assert(runtime_load(vararg_table_list_source,
  "=runtime-ir-open-vararg-table-list-two", "t", vararg_table_list_env2))
local vararg_table_list1, vararg_table_list2 = vararg_table_list_factory1(), vararg_table_list_factory2()
assert(debug.getinfo(vararg_table_list_factory1).what == "C" and
  debug.getinfo(vararg_table_list1).what == "C" and debug.getinfo(vararg_table_list2).what == "C",
  "open vararg table-list did not stay in interpreter closures")
local vararg_table_values1 = table.pack(vararg_table_list1(
  vararg_table_list_env.SHARED, "kept", nil, {}, nil))
local vararg_table_values2 = table.pack(vararg_table_list2(vararg_table_list_env2.SHARED, "other"))
assert(vararg_table_values1.n == 9 and vararg_table_values1[1] == "prefix" and
  vararg_table_values1[2] == vararg_table_list_env.SHARED and vararg_table_values1[3] == "kept" and
  vararg_table_values1[4] == nil and type(vararg_table_values1[5]) == "table" and
  vararg_table_values1[6] == nil and vararg_table_values1[7] == "marked" and
  vararg_table_values1[8] == 1 and vararg_table_values1[9] == true and
  vararg_table_values2.n == 9 and vararg_table_values2[2] == vararg_table_list_env2.SHARED and
  vararg_table_values2[3] == "other" and vararg_table_list_env.SIDE == 1 and
  vararg_table_list_env2.SIDE == 1 and vararg_table_values1[5] ~= vararg_table_values2[5],
  "open vararg table-list lost counts, nil holes, values, or state isolation")
local vararg_table_zero = table.pack(vararg_table_list1())
assert(vararg_table_zero.n == 9 and vararg_table_zero[1] == "prefix" and
  vararg_table_zero[2] == nil and vararg_table_list_env.SIDE == 11,
  "zero open varargs changed the fixed table prefix")
local parenthesized_vararg_list = assert(runtime_load([=[
  return function(...)
    local t = { "prefix", (...) }
    return t[1], t[2], t[3]
  end
]=], "=runtime-ir-parenthesized-vararg-table-list", "t", {}))()
local parenthesized_vararg_values = table.pack(parenthesized_vararg_list(11, 22))
assert(debug.getinfo(parenthesized_vararg_list).what == "C" and parenthesized_vararg_values.n == 3 and
  parenthesized_vararg_values[1] == "prefix" and parenthesized_vararg_values[2] == 11 and
  parenthesized_vararg_values[3] == nil,
  "parenthesized vararg table-list did not adjust to one result")
local vararg_table_boundary = assert(runtime_load(
  "return function(...) local t={'prefix', ...}; return t[2], t[17] end",
  "=runtime-ir-open-vararg-table-list-16", "t", {}))()
local vararg_boundary_args = {}
for i = 1, 16 do vararg_boundary_args[i] = i end
local vararg_boundary_values = table.pack(vararg_table_boundary(table.unpack(vararg_boundary_args, 1, 16)))
assert(debug.getinfo(vararg_table_boundary).what == "C" and vararg_boundary_values.n == 2 and
  vararg_boundary_values[1] == 1 and vararg_boundary_values[2] == 16,
  "16-vararg table-list boundary lost its final value")
local vararg_overflow_env = { SIDE = 0, SHARED = {} }
local vararg_overflow_factory = assert(runtime_load(vararg_table_list_source,
  "=runtime-ir-open-vararg-table-list-overflow", "t", vararg_overflow_env))
local vararg_overflow = vararg_overflow_factory()
local fixed_parameter_vararg_source =
  "SIDE=1; local function f(head, ...) local t={'prefix', ...}; return head,t[2] end; return f(1,2)"
local fixed_parameter_vararg_env = {}
local fixed_parameter_vararg_expected = table.pack(assert(load(fixed_parameter_vararg_source,
  "=PUC-fixed-parameter-open-vararg", "t", {}))())
local fixed_parameter_vararg_chunk = assert(runtime_load(fixed_parameter_vararg_source,
  "=runtime-ir-fixed-parameter-open-vararg", "t", fixed_parameter_vararg_env))
assert(debug.getinfo(fixed_parameter_vararg_chunk).what == "C" and fixed_parameter_vararg_env.SIDE == nil,
  "fixed-parameter/open-vararg chunk ran at load or fell back from the interpreter")
local fixed_parameter_vararg_actual = table.pack(fixed_parameter_vararg_chunk())
assert(fixed_parameter_vararg_actual.n == fixed_parameter_vararg_expected.n and
  fixed_parameter_vararg_actual[1] == fixed_parameter_vararg_expected[1] and
  fixed_parameter_vararg_actual[2] == fixed_parameter_vararg_expected[2] and
  fixed_parameter_vararg_actual[1] == 1 and fixed_parameter_vararg_actual[2] == 2 and
  fixed_parameter_vararg_env.SIDE == 1,
  "fixed-parameter/open-vararg final call differed from PUC")
print("OK fixed-parameter open-vararg table and final call match PUC")
local vararg_wide_values = table.pack(pcall(vararg_overflow,
  vararg_overflow_env.SHARED, "a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p"))
print("LNC_WIDE_TABLE status=" .. tostring(vararg_wide_values[1]) .. " count=" ..
  tostring(vararg_wide_values.n - 1) .. " sample=" .. tostring(vararg_wide_values[2]) .. ":" ..
  tostring(vararg_wide_values[4]) .. ":" .. tostring(vararg_wide_values[7]) .. ":" ..
  tostring(vararg_wide_values[8]) .. ":" .. tostring(vararg_wide_values[9]) .. ":" ..
  tostring(vararg_wide_values[10]))
assert(vararg_wide_values[1] and vararg_wide_values.n == 10 and vararg_wide_values[2] == "prefix" and
  vararg_wide_values[3] == vararg_overflow_env.SHARED and vararg_wide_values[4] == "a" and
  vararg_wide_values[7] == "d" and vararg_wide_values[8] == "marked" and
  vararg_wide_values[9] == 1 and vararg_wide_values[10] == true,
  "17+ open-vararg table-list values lost their count, order, or rooted prefix")
local vararg_recovery = table.pack(vararg_table_list1("recovered"))
assert(vararg_recovery.n == 9 and vararg_recovery[2] == "recovered" and
  vararg_table_list_env.SIDE == 111,
  "protected open vararg overflow damaged interpreter recovery")
end
local badtable = assert(load("local n = 1; return n.missing", "=runtime-ir-table-error", "t", {}))
local btok, bterr = pcall(badtable)
assert(not btok and type(bterr) == "string")
assert(select(3, t1()) == 6, "valid table closure failed after protected table error")
local closure_src = "local shared = 0; local function inc() shared = shared + STEP; return shared end; local function read() return shared end; return inc, read"
local closure_env1, closure_env2 = { STEP = 2 }, { STEP = 10 }
local make1 = assert(load(closure_src, "=runtime-ir-closures-one", "t", closure_env1))
local make2 = assert(load(closure_src, "=runtime-ir-closures-two", "t", closure_env2))
assert(debug.getupvalue(make1, 5) == nil, "nested closure chunk escaped the IR-only JIT eligibility gate")
local inc1, read1 = make1()
local inc2, read2 = make2()
assert(debug.getinfo(inc1).what == "C" and debug.getinfo(read1).what == "C")
assert(inc1() == 2 and read1() == 2 and inc2() == 10 and read2() == 10 and
  inc1() == 4 and read1() == 4 and read2() == 10,
  "escaped closures lost shared or per-load captured state")
collectgarbage("collect")
assert(inc1() == 6 and read1() == 6 and read2() == 10,
  "captured nested closures lost their shared cells across a full collection")
if os.getenv("LUANC_LOAD_POLICY") == "jit" then
  assert(debug.getupvalue(make1, 5) == nil and debug.getupvalue(inc1, 5) == nil,
    "capturing closure unexpectedly entered the native JIT tier")
end
do
local pure_child_source = [=[
local function make_adder()
  return function(a, b) return a + b end
end
return make_adder
]=]
local pure_child_env1, pure_child_env2 = {}, {}
local pure_child_oracle_make = assert(load(pure_child_source,
  "=puc-ir-pure-nested-child", "t", {}))()
local pure_child_oracle_add = pure_child_oracle_make()
local pure_child_make1 = assert(runtime_load(pure_child_source,
  "=runtime-ir-pure-nested-child-one", "t", pure_child_env1))
local pure_child_make2 = assert(runtime_load(pure_child_source,
  "=runtime-ir-pure-nested-child-two", "t", pure_child_env2))
local pure_child_add1, pure_child_add2 = pure_child_make1()(), pure_child_make2()()
local pure_child_actual_a = pure_child_add1(2, 3)
local pure_child_actual_b = pure_child_add1(10, 1)
local pure_child_actual_c = pure_child_add2(-4, 9)
local pure_child_oracle_b = pure_child_oracle_add(10, 1)
local pure_child_oracle_c = pure_child_oracle_add(-4, 9)
assert(debug.getinfo(pure_child_make1).what == "C" and debug.getinfo(pure_child_add1).what == "C" and
  debug.getinfo(pure_child_add2).what == "C" and pure_child_actual_a == 5 and
  pure_child_actual_b == pure_child_oracle_b and pure_child_actual_c == pure_child_oracle_c,
  "escaped no-capture child closure differs from PUC Lua")
if os.getenv("LUANC_LOAD_POLICY") == "jit" then
  assert(debug.getupvalue(pure_child_add1, 5) == nil and
    debug.getupvalue(pure_child_add2, 5) == nil,
    "nested child unexpectedly entered the top-level JIT tier")
else
  assert(debug.getupvalue(pure_child_add1, 5) == nil,
    "interpreter-only nested child unexpectedly carries a JIT tier")
end
collectgarbage("collect")
assert(pure_child_add1(40, 2) == 42 and pure_child_add2(7, 8) == 15,
  "nested child closure changed across collection or independent environments")
print("OK nested no-capture arithmetic closure matches PUC; nested closures remain in IR")
end
local error_closure = assert(load(
  "local count=0; local function bump(v) count=count+v; return count end; return bump",
  "=runtime-ir-closure-error", "t", {}))()
local closure_ok, closure_err = pcall(error_closure, "bad")
assert(not closure_ok and type(closure_err) == "string" and error_closure(3) == 3,
  "nested closure error cleanup damaged captured state or later calls")
local open_source = string.sub("xreturn ID, select(2, 1, nil, 3, nil)", 2)
local open_env1, open_env2 = { ID = "open-one", select = select }, { ID = "open-two", select = select }
local open1 = assert(load(open_source, "=runtime-ir-open-results-one", "t", open_env1))
local open2 = assert(load(open_source, "=runtime-ir-open-results-two", "t", open_env2))
assert(debug.getupvalue(open1, 5) == nil and debug.getupvalue(open2, 5) == nil,
  "open-result call escaped the interpreter tier")
local open_values1, open_values2 = table.pack(open1()), table.pack(open2())
assert(open_values1.n == 4 and open_values1[1] == "open-one" and open_values1[2] == nil and
  open_values1[3] == 3 and open_values1[4] == nil and open_values2.n == 4 and
  open_values2[1] == "open-two" and open_values2[2] == nil and open_values2[3] == 3 and open_values2[4] == nil)
local open_zero = assert(load(string.sub("xreturn 9, select(3, 'a', 'b')", 2),
  "=runtime-ir-open-zero", "t", { select = select }))
local open_adjusted = assert(load(string.sub("xreturn 9, (select(2, 1, nil, 3))", 2),
  "=runtime-ir-open-adjusted", "t", { select = select }))
local open_zero_values, adjusted_values = table.pack(open_zero()), table.pack(open_adjusted())
assert(open_zero_values.n == 1 and open_zero_values[1] == 9 and
  adjusted_values.n == 2 and adjusted_values[1] == 9 and adjusted_values[2] == nil)
local open_limit = assert(load(string.sub(
  "xreturn 9, select(1, 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15)", 2),
  "=runtime-ir-open-limit", "t", { select = select }))
local open_limit_values = table.pack(open_limit())
assert(open_limit_values.n == 16 and open_limit_values[1] == 9 and
  open_limit_values[16] == 15, "maximum supported fixed call arity lost open results")
local unsupported_open_env = { SIDE = nil, select = select }
local unsupported_open = load(string.sub(
  "xSIDE=1; return 9,select(1,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16)", 2),
  "=runtime-ir-open-too-many-args", "t", unsupported_open_env)
assert(unsupported_open == nil and unsupported_open_env.SIDE == nil,
  "open-result call over the fixed argument bound was accepted")
local open_error = assert(load(string.sub("xreturn 9, error('open result error')", 2),
  "=runtime-ir-open-error", "t", { error = error }))
local open_error_ok, open_error_value = pcall(open_error)
assert(not open_error_ok and type(open_error_value) == "string" and table.pack(open1()).n == 4,
  "open-result call error damaged its output or later interpreter calls")
local nested_open_source = string.sub(
  "xlocal function get() return 7, select(2, 1, nil, 3, nil) end; return ID, get()", 2)
local nested_open = assert(load(nested_open_source, "=runtime-ir-nested-open", "t",
  { ID = "nested-open", select = select }))
local nested_open_values = table.pack(nested_open())
assert(nested_open_values.n == 5 and nested_open_values[1] == "nested-open" and
  nested_open_values[2] == 7 and nested_open_values[3] == nil and
  nested_open_values[4] == 3 and nested_open_values[5] == nil,
  "open results from an escaped leaf closure were not forwarded")
local function collect(...) return table.pack(...) end
local function many_open() return 11, nil, 33, nil end
local function no_open() return end
local calltail_env = { collect = collect, many_open = many_open, no_open = no_open }
local calltail_fn = assert(load(string.sub("xlocal result=collect('prefix', many_open()); return result.n,result[1],result[2],result[3],result[4],result[5]", 2),
  "=runtime-ir-open-final-call-argument", "t", calltail_env))
assert(debug.getinfo(calltail_fn).what == "C", "open-argument fixture did not load as an interpreter closure")
local calltail_values = table.pack(calltail_fn())
assert(calltail_values.n == 6 and calltail_values[1] == 5 and calltail_values[2] == "prefix" and
  calltail_values[3] == 11 and calltail_values[4] == nil and calltail_values[5] == 33 and calltail_values[6] == nil)
local calltail_zero = assert(load(string.sub("xlocal result=collect('prefix', no_open()); return result.n,result[1]", 2),
  "=runtime-ir-zero-final-call-argument", "t", calltail_env))
assert(debug.getinfo(calltail_zero).what == "C", "zero-result fixture did not load as an interpreter closure")
local calltail_zero_values = table.pack(calltail_zero())
assert(calltail_zero_values.n == 2 and calltail_zero_values[1] == 1 and
  calltail_zero_values[2] == "prefix")
do
local wide_source = [=[
local function bounce(...) return ... end
local function packed(...)
  local values = pack(...)
  return values.n, values[1], values[64], values[96]
end
local function listed(...) return { "prefix", ... } end
local function failing(...) fail(...); return 1 end
return bounce, packed, listed, failing
]=]
local wide_env = { pack = table.pack, fail = function() error("wide call failure") end }
local wide_make = assert(runtime_load(wide_source, "=runtime-ir-wide-varargs", "t", wide_env))
assert(debug.getinfo(wide_make).what == "C", "wide-vararg fixture did not load as an interpreter closure")
if os.getenv("LUANC_LOAD_POLICY") == "jit" then
  local tier_name = debug.getupvalue(wide_make, 5)
  assert(tier_name == nil, "wide vararg/closure chunk became JIT eligible")
end
local wide_bounce, wide_packed_fn, wide_listed_fn, wide_failing = wide_make()
assert(debug.getinfo(wide_bounce).what == "C" and debug.getinfo(wide_packed_fn).what == "C" and
  debug.getinfo(wide_listed_fn).what == "C" and debug.getinfo(wide_failing).what == "C",
  "wide-vararg helper escaped the interpreter tier")
local wide_args = {}
for i = 1, 96 do
  if i % 11 == 0 then wide_args[i] = nil
  elseif i == 64 then wide_args[i] = { marker = "rooted-table" }
  elseif i == 96 then wide_args[i] = "trailing-value"
  else wide_args[i] = i end
end
local wide_values = table.pack(wide_bounce(table.unpack(wide_args, 1, 96)))
assert(wide_values.n == 96 and wide_values[1] == 1 and wide_values[11] == nil and
  wide_values[64] == wide_args[64] and wide_values[96] == "trailing-value",
  "wide open-vararg tail forwarding lost arity, nils, or rooted values")
local wide_packed = table.pack(wide_packed_fn(table.unpack(wide_args, 1, 96)))
assert(wide_packed.n == 4 and wide_packed[1] == 96 and wide_packed[2] == 1 and
  wide_packed[3] == wide_args[64] and wide_packed[4] == "trailing-value",
  "wide non-tail vararg call lost argument count or object roots")
local wide_list = wide_listed_fn(table.unpack(wide_args, 1, 96))
assert(wide_list[1] == "prefix" and wide_list[2] == 1 and wide_list[12] == nil and
  wide_list[65] == wide_args[64] and wide_list[97] == "trailing-value",
  "wide vararg table-list lost nil holes or object roots")
local wide_zero = table.pack(wide_bounce())
local wide_zero_list = wide_listed_fn()
assert(wide_zero.n == 0 and wide_zero_list[1] == "prefix" and wide_zero_list[2] == nil,
  "zero-argument open-vararg call or table-list changed Lua result count")
local wide_error = table.pack(pcall(wide_failing, table.unpack(wide_args, 1, 96)))
assert(not wide_error[1] and type(wide_error[2]) == "string" and
  table.pack(wide_bounce(table.unpack(wide_args, 1, 96))).n == 96,
  "wide vararg call error did not restore the Lua stack for later calls")
print("OK scalable vararg windows: 96 arguments/results, nil holes, zero args, rooted table")
end
local function test_composed_open_varargs()
local composed_source = [=[
local function inner(fixed, ...) return fixed, ... end
local function outer(...)
  SIDE = SIDE + 1
  local values = pack(...)
  return values.n, values[1], values[3], values[4]
end
  local function forward(...)
  local count, first, third, fourth = outer('outer-prefix', inner('inner-prefix', ...))
  return count, first, third, fourth
end
  local function discard(...) outer('outer-prefix', inner('inner-prefix', ...)) end
  return forward, discard
]=]
local composed_env1 = { SIDE = 0, pack = table.pack }
local composed_env2 = { SIDE = 0, pack = table.pack }
local composed_oracle_env = { SIDE = 0, pack = table.pack }
local composed_oracle = assert(load(composed_source,
  "=puc-runtime-ir-open-vararg-call-composition", "t", composed_oracle_env))()
local composed_fn1, composed_discard1 = assert(runtime_load(composed_source,
  "=runtime-ir-open-vararg-call-composition-one", "t", composed_env1))()
local composed_fn2, composed_discard2 = assert(runtime_load(composed_source,
  "=runtime-ir-open-vararg-call-composition-two", "t", composed_env2))()
assert(debug.getinfo(composed_fn1).what == "C" and debug.getinfo(composed_fn2).what == "C",
  "composed open-vararg call escaped the interpreter tier")
assert(debug.getinfo(composed_discard1).what == "C" and debug.getinfo(composed_discard2).what == "C",
  "discarded composed open-vararg call escaped the interpreter tier")
local composed_zero = table.pack(composed_fn1())
assert(composed_zero.n == 4 and composed_zero[1] == 2 and composed_zero[2] == "outer-prefix" and
  composed_zero[3] == nil and composed_zero[4] == nil,
  "zero composed varargs differed from the PUC Lua oracle")
local composed_sparse = table.pack(composed_fn2(11, nil, 33))
assert(composed_sparse.n == 4 and composed_sparse[1] == 5 and composed_sparse[2] == "outer-prefix" and
  composed_sparse[3] == 11 and composed_sparse[4] == nil and
  composed_env1.SIDE == 1 and composed_env2.SIDE == 1,
  "composed open-vararg call lost nil holes or per-environment state")
local composed_max_args = {}
for i = 1, 14 do composed_max_args[i] = i end
local composed_max = table.pack(composed_fn1(table.unpack(composed_max_args, 1, 14)))
assert(composed_max.n == 4 and composed_max[1] == 16 and composed_max[2] == "outer-prefix" and
  composed_max[3] == 1 and composed_max[4] == 2,
  "composed open-vararg call lost the 16-argument boundary")
local composed_wide = table.pack(composed_fn1(
  1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15))
local composed_wide_oracle = table.pack(composed_oracle(
  1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15))
assert(composed_wide.n == 4 and composed_wide[1] == 17 and
  composed_wide[2] == "outer-prefix" and composed_wide[3] == 1 and
  composed_wide[4] == 2 and composed_env1.SIDE == 3 and composed_wide.n == composed_wide_oracle.n,
  "composed 17-argument call lost its dynamically produced suffix")
for i = 1, composed_wide_oracle.n do
  assert(composed_wide[i] == composed_wide_oracle[i],
    "composed 17-argument call differs from PUC at result " .. i)
end
local composed_recovered = table.pack(composed_fn1(7, nil, 9))
assert(composed_recovered.n == 4 and composed_recovered[1] == 5 and composed_recovered[3] == 7 and
  composed_recovered[4] == nil and composed_env1.SIDE == 4,
  "composed wide call damaged later interpreter calls")
composed_discard1(11, nil, 33)
composed_discard2()
assert(composed_env1.SIDE == 5 and composed_env2.SIDE == 2,
  "discarded composed call did not execute once per isolated environment")
print("OK composed open-vararg/open-result call: PUC 5.4 counts, nils, bounds, and recovery")
end
test_composed_open_varargs()
do
local composed_return_source = [=[
local function inner(fixed, ...)
  INNER = (INNER or 0) + 1
  if ... == 'zero-inner-results' then return end
  return fixed, ...
end
local function outer(...)
  SIDE = SIDE + 1
  return ...
end
local function forward(...)
  return outer('outer-prefix', inner('inner-prefix', ...))
end
return forward
]=]
local composed_return_reference_env = { SIDE = 0, INNER = 0 }
local composed_return_interpreter_env = { SIDE = 0, INNER = 0 }
local composed_return_reference = assert(load(composed_return_source,
  "=puc-open-composed-return", "t", composed_return_reference_env))
local composed_return_chunk = assert(runtime_load(composed_return_source,
  "=runtime-ir-open-composed-return", "t", composed_return_interpreter_env))
local composed_return_oracle = composed_return_reference()
local composed_return_interpreter = composed_return_chunk()
assert(debug.getinfo(composed_return_chunk).what == "C" and
  debug.getinfo(composed_return_interpreter).what == "C",
  "open-result composed return escaped the interpreter tier")
local function assert_same_results(label, actual, expected)
  assert(actual.n == expected.n, label .. " result count " .. actual.n .. " ~= " .. expected.n)
  for i = 1, expected.n do
    assert(actual[i] == expected[i], label .. " result " .. i .. " differs")
  end
end
local function composed_return_case(label, ...)
  local args = table.pack(...)
  local expected = table.pack(composed_return_oracle(table.unpack(args, 1, args.n)))
  local actual = table.pack(composed_return_interpreter(table.unpack(args, 1, args.n)))
  assert_same_results(label, actual, expected)
end
composed_return_case("zero composed open-return varargs")
composed_return_case("zero inner open results", "zero-inner-results")
composed_return_case("sparse composed open-return varargs", 11, nil, 33)
local composed_return_identity = {}
composed_return_case("object identity and nil forwarding", composed_return_identity, nil,
  composed_return_identity)
local composed_return_boundary = {}
for i = 1, 14 do composed_return_boundary[i] = i end
composed_return_case("16-argument composed open-return boundary",
  table.unpack(composed_return_boundary, 1, 14))
assert(composed_return_reference_env.SIDE == composed_return_interpreter_env.SIDE and
  composed_return_reference_env.INNER == composed_return_interpreter_env.INNER,
  "successful composed open-return calls diverged from PUC side effects")
local composed_return_wide_args = {}
for i = 1, 15 do composed_return_wide_args[i] = i end
composed_return_case("17-argument composed open-return window",
  table.unpack(composed_return_wide_args, 1, 15))
composed_return_case("post-wide-call recovery", 7, nil, 9)
assert(composed_return_reference_env.SIDE == composed_return_interpreter_env.SIDE and
  composed_return_reference_env.INNER == composed_return_interpreter_env.INNER,
  "protected recovery diverged from PUC side effects")
local composed_return_paren_source = string.gsub(composed_return_source,
  "inner%('inner%-prefix', %.%.%.%)", "(inner('inner-prefix', ...))")
local composed_return_paren_ref = assert(load(composed_return_paren_source,
  "=puc-open-composed-return-paren", "t", { SIDE = 0, INNER = 0 }))()
local composed_return_paren_chunk = assert(runtime_load(composed_return_paren_source,
  "=runtime-ir-open-composed-return-paren", "t", { SIDE = 0, INNER = 0 }))
local composed_return_paren = composed_return_paren_chunk()
assert(debug.getinfo(composed_return_paren).what == "C")
local composed_return_paren_actual = table.pack(composed_return_paren(11, nil, 33))
local composed_return_paren_expected = table.pack(composed_return_paren_ref(11, nil, 33))
assert_same_results("parenthesized open composed call", composed_return_paren_actual,
  composed_return_paren_expected)
assert(composed_return_paren_actual.n == 2 and composed_return_paren_actual[1] == "outer-prefix" and
  composed_return_paren_actual[2] == "inner-prefix",
  "parenthesized open inner call did not truncate to one result")
local event_source = assert(os.getenv("LUANC_EVENT_SOURCE"), "shared PUC event fixture was not supplied")
local event_interpreter_env = { pack = table.pack, EVENT = 0, EMIT = 0, ORDER = true }
local event_chunk = assert(runtime_load(event_source, "=runtime-open-result-event-matrix", "t",
  event_interpreter_env))
assert(debug.getinfo(event_chunk).what == "C", "event matrix chunk did not use the IR closure")
local event_actual = table.pack(event_chunk())
local function event_pack_summary(values)
  local fields = { tostring(values.n) }
  for i = 1, values.n do
    local item = values[i]
    if type(item) == "table" then
      local pieces = { tostring(item.n) }
      for j = 1, item.n do pieces[#pieces + 1] = item[j] == nil and "_" or tostring(item[j]) end
      fields[#fields + 1] = table.concat(pieces, ":")
    else fields[#fields + 1] = tostring(item) end
  end
  return table.concat(fields, ";")
end
print("LNC_EVENT_RAW " .. event_pack_summary(event_actual) .. " state=" ..
  tostring(event_interpreter_env.EVENT) .. ":" .. tostring(event_interpreter_env.EMIT))
for event_index = 1, 3 do
  assert(type(event_actual[event_index]) == "table", "event result is not a packed argument record")
end
assert(event_actual[1].n == 5 and event_actual[1][1] == "pickup" and
  event_actual[1][2] == "coin" and event_actual[1][3] == nil and
  event_actual[1][4] == 7 and event_actual[1][5] == nil and
  event_actual[2].n == 2 and event_actual[2][1] == "pickup" and
  event_actual[2][2] == "coin" and event_actual[3].n == 2 and
  event_actual[3][1] == "coin" and event_actual[3][2] == "pickup" and
  event_actual[4].n == 5 and event_actual[4][1] == "assignment" and
  event_actual[4][2] == "coin" and event_actual[4][3] == nil and
  event_actual[4][4] == 7 and event_actual[4][5] == nil and
  event_actual[5].n == 6 and event_actual[5][1] == "table-prefix" and
  event_actual[5][2] == "table" and event_actual[5][3] == "coin" and
  event_actual[5][4] == nil and event_actual[5][5] == 7 and event_actual[5][6] == nil and
  event_actual[6].n == 7 and event_actual[6][1] == "pickup" and
  event_actual[6][2] == "middle" and event_actual[6][3] == "inner" and
  event_actual[6][4] == "coin" and event_actual[6][5] == nil and
  event_actual[6][6] == 7 and event_actual[6][7] == nil and
  event_interpreter_env.EVENT == 6 and event_interpreter_env.EMIT == 4 and
  event_interpreter_env.ORDER,
  "event list expansion, parenthesized adjustment, first-argument adjustment, or order diverged")
print("LNC_EVENT_RESULT " .. event_pack_summary(event_actual))
local mixed_helper_source = assert(os.getenv("LUANC_MIXED_HELPER_SOURCE"),
  "mixed numeric helper source was not provided")
local mixed_outer_source = assert(os.getenv("LUANC_MIXED_OUTER_SOURCE"),
  "mixed event script source was not provided")
local mixed_env = { state = { frames = 0, score = 0, order = 0 } }
local mixed_helper = assert(runtime_load(mixed_helper_source, "=runtime-mixed-game-helper", "t", mixed_env))
mixed_env.physics = mixed_helper
local mixed_outer = assert(runtime_load(mixed_outer_source, "=runtime-mixed-game-outer", "t", mixed_env))
assert(debug.getinfo(mixed_helper).what == "C" and debug.getinfo(mixed_outer).what == "C")
local mixed_outer_tier = debug.getupvalue(mixed_outer, 5)
assert(mixed_outer_tier ~= "jit", "effectful mixed event script unexpectedly got a JIT tier")
local mixed_events = {
  { id = 1, speed = 2, mass = 1 },
  { id = 2, speed = 3, mass = 2 },
  { id = 3, speed = 4, mass = 1 },
}
local mixed_first = {}
for frame = 1, 3 do
  mixed_env.event = mixed_events[frame]
  local result = table.pack(mixed_outer())
  local points = mixed_events[frame].speed * mixed_events[frame].speed + mixed_events[frame].mass * 3
  assert(result.n == 3 and result[1] == frame and result[2] == mixed_env.state.score and result[3] == points,
    "mixed event result differs from PUC Lua")
  mixed_first[#mixed_first + 1] = table.concat({ tostring(result[1]), tostring(result[2]),
    tostring(result[3]) }, ":")
  if os.getenv("LUANC_LOAD_POLICY") == "jit" and frame < 3 then
    local helper_name, target = debug.getupvalue(mixed_helper, 5)
    assert(helper_name == "jit" and target == nil,
      "pure numeric helper promoted before three successful calls")
  end
end
local mixed_trace = table.concat(mixed_first, ";")
assert(mixed_trace == "1:7:7;2:22:15;3:41:19" and mixed_env.state.frames == 3 and
  mixed_env.state.score == 41 and mixed_env.state.order == 123,
  "mixed event order or state does not match PUC Lua")
local mixed_policy = os.getenv("LUANC_LOAD_POLICY")
if mixed_policy == "jit" then
  local helper_name, target = debug.getupvalue(mixed_helper, 5)
  local calls_name, calls = debug.getupvalue(mixed_helper, 6)
  local target_info = type(target) == "function" and debug.getinfo(target) or nil
  assert(helper_name == "jit" and type(target) == "function" and
    calls_name == "calls" and calls == 3,
    "pure numeric helper promotion state differs: tier=" .. tostring(helper_name) ..
    " target=" .. type(target) .. " what=" .. tostring(target_info and target_info.what) ..
    " calls=" .. tostring(calls_name) .. "/" .. tostring(calls))
else
  assert(debug.getupvalue(mixed_helper, 5) ~= "jit",
    "interpreter-only helper unexpectedly carries a JIT tier")
end
do
  local extra = { [1] = 9, [3] = 11 }
  local expanded = table.pack(mixed_helper(5, 4, table.unpack(extra, 1, 18)))
  assert(expanded.n == 1 and expanded[1] == 37,
    "numeric helper changed fixed-input semantics with extra or nil-hole arguments")
end
do
  local bad_args = { [1] = "bad", [2] = 4, [4] = 11 }
  local ok, err = pcall(mixed_helper, table.unpack(bad_args, 1, 20))
  assert(not ok and type(err) == "string" and mixed_helper(5, 4) == 37,
    "numeric helper protected error or recovery differed from PUC")
end
print("LNC_MIXED_GAME_FIRST " .. mixed_trace .. " state=" .. mixed_env.state.frames .. ":" ..
  mixed_env.state.score .. ":" .. mixed_env.state.order .. " policy=" .. mixed_policy)
print("OK effectful game event script calls an independently loaded numeric helper")
local host_global_calls = 0
local previous_hidden_api = _G.hidden_game_api
_G.hidden_game_api = function() host_global_calls = host_global_calls + 1; return "leaked" end
local missing_marks = {}
local missing_api_env = { mark = function(value) missing_marks[#missing_marks + 1] = value end }
local missing_api_source = "mark('before'); local n = hidden_game_api(); mark('after'); return n"
local missing_api_fn = assert(runtime_load(missing_api_source,
  "=runtime-missing-limited-game-api", "t", missing_api_env))
assert(debug.getinfo(missing_api_fn).what == "C" and #missing_marks == 0 and host_global_calls == 0,
  "loading the dynamic limited-API fixture executed source effects")
local missing_api_ok, missing_api_error = pcall(missing_api_fn)
assert(not missing_api_ok and type(missing_api_error) == "string" and #missing_marks == 1 and
  missing_marks[1] == "before" and host_global_calls == 0,
  "missing explicit API did not preserve prior effect, stop before later effect, or isolate globals")
_G.hidden_game_api = previous_hidden_api
print("OK open-result composed return: PUC 5.4 counts, nils, limits, and recovery")
local generic_for_source = [=[
local total = 0
for key, value in iterator, 3, 0, closer do
  total = total + key
  if key == 2 and value == "value-2" then total = total + 10 end
  if MODE == "break" then break end
  if MODE == "error" then error("generic-for-body-error") end
end
return total
]=]
local function make_generic_for_env()
  local env = { MODE = "normal", EVENTS = {}, ITER = {}, error = error }
  env.iterator = function(state, control)
    env.ITER[#env.ITER + 1] = tostring(control)
    local next_key = control + 1
    if next_key > state then return nil, "ignored-after-nil" end
    return next_key, "value-" .. next_key
  end
  env.closer = setmetatable({ events = env.EVENTS }, {
    __close = function(self, err)
      self.events[#self.events + 1] = err == nil and "normal" or "error"
    end,
  })
  return env
end
local generic_puc_env, generic_ir_env = make_generic_for_env(), make_generic_for_env()
local generic_puc_fn = assert(load(generic_for_source, "=puc-generic-for-close", "t", generic_puc_env))
local generic_ir_fn, generic_ir_error = runtime_load(generic_for_source,
  "=runtime-generic-for-close", "t", generic_ir_env)
assert(generic_ir_fn, generic_ir_error)
assert(debug.getinfo(generic_ir_fn).what == "C", "generic-for fixture did not use the IR interpreter")
local generic_for_scenarios = {}
local function generic_for_case(mode, want_total, want_close)
  generic_puc_env.MODE, generic_ir_env.MODE = mode, mode
  local puc_ok, puc_value = pcall(generic_puc_fn)
  local ir_ok, ir_value = pcall(generic_ir_fn)
  assert(puc_ok == ir_ok, "generic-for PUC/interpreter status mismatch for " .. mode)
  assert(#generic_ir_env.EVENTS == #generic_puc_env.EVENTS and
    generic_ir_env.EVENTS[#generic_ir_env.EVENTS] == want_close and
    generic_puc_env.EVENTS[#generic_puc_env.EVENTS] == want_close,
    "generic-for fourth-value close mismatch for " .. mode)
  if mode == "error" then
    assert(not ir_ok and type(ir_value) == "string" and type(puc_value) == "string" and
      string.find(ir_value, "generic%-for%-body%-error") and
      string.find(puc_value, "generic%-for%-body%-error"),
      "generic-for body error was not preserved")
  else
    assert(ir_ok and ir_value == want_total and puc_value == want_total,
      "generic-for multiple iterator results/exit mismatch for " .. mode ..
      ": PUC=" .. tostring(puc_ok) .. "/" .. tostring(puc_value) ..
      " IR=" .. tostring(ir_ok) .. "/" .. tostring(ir_value) ..
      " closes=" .. #generic_puc_env.EVENTS .. "/" .. #generic_ir_env.EVENTS ..
      " iter=" .. table.concat(generic_puc_env.ITER, ",") .. "/" ..
      table.concat(generic_ir_env.ITER, ","))
  end
  generic_for_scenarios[#generic_for_scenarios + 1] = mode .. "=" .. tostring(ir_value)
end
generic_for_case("normal", 16, "normal")
generic_for_case("break", 1, "normal")
generic_for_case("error", nil, "error")
generic_for_case("normal", 16, "normal") -- recovery after protected iterator-body error
assert(#generic_ir_env.EVENTS == 4 and generic_ir_env.EVENTS[1] == "normal" and
  generic_ir_env.EVENTS[2] == "normal" and generic_ir_env.EVENTS[3] == "error" and
  generic_ir_env.EVENTS[4] == "normal", "generic-for closers did not run exactly once per exit")
print("LNC_GENERIC_FOR_RESULT " .. table.concat(generic_for_scenarios, ";") ..
  ";close=normal,normal,error,normal")
print("OK generic-for multiple results and to-be-closed cleanup: normal, break, error, recovery")
local nested_close_source = [=[
for outer in outer_iterator, 1, 0, outer_closer do
  for inner in inner_iterator, 1, 0, inner_closer do
    if MODE == "normal" then break end
    error("body-error")
  end
  break
end
return "ok"
]=]
local function error_tail(value)
  local tail = tostring(value):match("([^:]+)$") or tostring(value)
  return tail:match("^%s*(.-)%s*$")
end
local function make_nested_close_env(mode)
  local env = { MODE = mode, EVENTS = {}, error = error }
  env.outer_iterator = function(_, control) if control == 0 then return 1 end end
  env.inner_iterator = function(_, control) if control == 0 then return 1 end end
  local function make_closer(name, raise_during_error)
    return setmetatable({}, {
      __close = function(_, close_error)
        local label = close_error == nil and "normal" or error_tail(close_error)
        env.EVENTS[#env.EVENTS + 1] = name .. ":" .. label
        if raise_during_error and close_error ~= nil then error("inner-close-error") end
      end,
    })
  end
  env.outer_closer = make_closer("outer", false)
  env.inner_closer = make_closer("inner", mode == "close-error")
  return env
end
local nested_close_results = {}
for _, mode in ipairs({ "normal", "error", "close-error" }) do
  local nested_puc_env = make_nested_close_env(mode)
  local nested_ir_env = make_nested_close_env(mode)
  local nested_puc = assert(load(nested_close_source, "=puc-nested-close", "t", nested_puc_env))
  local nested_ir, nested_ir_load_error = runtime_load(nested_close_source,
    "=runtime-nested-close", "t", nested_ir_env)
  assert(nested_ir, nested_ir_load_error)
  assert(debug.getinfo(nested_ir).what == "C", "nested close fixture did not use the IR interpreter")
  local nested_puc_ok, nested_puc_value = pcall(nested_puc)
  local nested_ir_ok, nested_ir_value = pcall(nested_ir)
  assert(nested_puc_ok == nested_ir_ok, "nested close status mismatch for " .. mode)
  if mode == "normal" then
    assert(nested_puc_ok and nested_puc_value == "ok" and nested_ir_value == "ok",
      "nested normal close changed the return value")
  else
    local puc_message, ir_message = error_tail(nested_puc_value), error_tail(nested_ir_value)
    local expected_error = mode == "close-error" and "inner-close-error" or "body-error"
    assert(not nested_puc_ok and puc_message == expected_error and ir_message == expected_error,
      "nested close error propagation mismatch for " .. mode ..
      ": PUC=" .. tostring(nested_puc_value) .. " IR=" .. tostring(nested_ir_value))
  end
  local puc_events, ir_events = table.concat(nested_puc_env.EVENTS, ","),
    table.concat(nested_ir_env.EVENTS, ",")
  assert(puc_events == ir_events, "nested close order/error mismatch for " .. mode ..
    ": PUC=" .. puc_events .. " IR=" .. ir_events)
  nested_close_results[#nested_close_results + 1] = mode .. "=" .. puc_events
  if mode == "close-error" then
    nested_puc_env.MODE, nested_ir_env.MODE = "normal", "normal"
    nested_puc_env.EVENTS, nested_ir_env.EVENTS = {}, {}
    local recovery_puc_ok, recovery_puc_value = pcall(nested_puc)
    local recovery_ir_ok, recovery_ir_value = pcall(nested_ir)
    local recovery_puc_events, recovery_ir_events = table.concat(nested_puc_env.EVENTS, ","),
      table.concat(nested_ir_env.EVENTS, ",")
    assert(recovery_puc_ok and recovery_ir_ok and recovery_puc_value == "ok" and
      recovery_ir_value == "ok" and recovery_puc_events == "inner:normal,outer:normal" and
      recovery_ir_events == recovery_puc_events,
      "nested close-error recovery failed: PUC=" .. recovery_puc_events ..
      " IR=" .. recovery_ir_events)
    nested_close_results[#nested_close_results + 1] = "recovery=" .. recovery_ir_events
  end
end
local nested_close_summary = table.concat(nested_close_results, ";")
assert(nested_close_summary ==
  "normal=inner:normal,outer:normal;error=inner:body-error,outer:body-error;" ..
  "close-error=inner:body-error,outer:inner-close-error;" ..
  "recovery=inner:normal,outer:normal", "PUC nested close oracle mismatch")
print("LNC_NESTED_CLOSE_RESULT " .. nested_close_summary)
print("OK nested close order and replacement error propagation")
local generic_arity_source = [=[
for first, second, third in iterator, MODE, 0 do
  record(first, second, third)
end
return "done"
]=]
local function make_generic_arity_env()
  local env = { MODE = "zero", ROWS = {} }
  env.iterator = function(mode, control)
    if control ~= 0 then return nil, "ignored-after-first", "ignored-third" end
    if mode == "zero" then return end
    if mode == "one" then return "one" end
    if mode == "holes" then return "first", nil, "third" end
    if mode == "nil-first" then return nil, "ignored", "tail" end
  end
  env.record = function(first, second, third)
    env.ROWS[#env.ROWS + 1] = table.pack(first, second, third)
  end
  return env
end
local arity_puc_env, arity_ir_env = make_generic_arity_env(), make_generic_arity_env()
local arity_puc = assert(load(generic_arity_source, "=puc-generic-arity", "t", arity_puc_env))
local arity_ir, arity_ir_load_error = runtime_load(generic_arity_source,
  "=runtime-generic-arity", "t", arity_ir_env)
assert(arity_ir, arity_ir_load_error)
assert(debug.getinfo(arity_ir).what == "C", "generic arity fixture did not use the IR interpreter")
local generic_arity_cases = {}
local function generic_arity_case(mode, expected)
  arity_puc_env.MODE, arity_ir_env.MODE = mode, mode
  arity_puc_env.ROWS, arity_ir_env.ROWS = {}, {}
  local puc_ok, puc_value = pcall(arity_puc)
  local ir_ok, ir_value = pcall(arity_ir)
  assert(puc_ok and ir_ok and puc_value == "done" and ir_value == "done",
    "generic iterator arity status mismatch for " .. mode)
  local puc_rows, ir_rows = arity_puc_env.ROWS, arity_ir_env.ROWS
  assert(#puc_rows == #ir_rows and #ir_rows == #expected,
    "generic iterator arity count mismatch for " .. mode)
  for i, row in ipairs(expected) do
    assert(puc_rows[i].n == 3 and ir_rows[i].n == 3 and
      puc_rows[i][1] == row[1] and puc_rows[i][2] == row[2] and puc_rows[i][3] == row[3] and
      ir_rows[i][1] == row[1] and ir_rows[i][2] == row[2] and ir_rows[i][3] == row[3],
      "generic iterator nil-hole/arity mismatch for " .. mode)
  end
  if #expected == 0 then
    generic_arity_cases[#generic_arity_cases + 1] = mode .. "=0"
  else
    local row = ir_rows[1]
    local function show(value) return value == nil and "_" or tostring(value) end
    generic_arity_cases[#generic_arity_cases + 1] = mode .. "=" ..
      show(row[1]) .. ":" .. show(row[2]) .. ":" .. show(row[3])
  end
end
generic_arity_case("zero", {})
generic_arity_case("one", { { "one", nil, nil } })
generic_arity_case("holes", { { "first", nil, "third" } })
generic_arity_case("nil-first", {})
local generic_arity_summary = table.concat(generic_arity_cases, ";")
assert(generic_arity_summary == "zero=0;one=one:_:_;holes=first:_:third;nil-first=0",
  "PUC generic iterator arity oracle mismatch")
print("LNC_GENERIC_ARITY_RESULT " .. generic_arity_summary)
print("OK generic-for zero, one, nil-hole, and nil-first iterator results")
end
local return_env, return_env2 = { SIDE = 0 }, { SIDE = 0 }
local open_return_source = [=[
local function outer(...)
  SIDE = SIDE + 1
  return ...
end
local function inner() return {}, "kept", nil, {} end
return outer("prefix", inner())
]=]
local open_return_fn = assert(runtime_load(open_return_source,
  "=runtime-ir-open-tail-return", "t", return_env))
local open_return_fn2 = assert(runtime_load(open_return_source,
  "=runtime-ir-open-tail-return-two", "t", return_env2))
assert(debug.getinfo(open_return_fn).what == "C" and debug.getinfo(open_return_fn2).what == "C" and
  return_env.SIDE == 0 and return_env2.SIDE == 0,
  "open tail-return program did not produce an interpreter closure before effects")
local open_return_values, open_return_values2 = table.pack(open_return_fn()), table.pack(open_return_fn2())
assert(open_return_values.n == 5 and open_return_values[1] == "prefix" and
  type(open_return_values[2]) == "table" and open_return_values[3] == "kept" and
  open_return_values[4] == nil and type(open_return_values[5]) == "table" and
  open_return_values2.n == 5 and open_return_values2[1] == "prefix" and
  type(open_return_values2[2]) == "table" and open_return_values2[3] == "kept" and
  open_return_values2[4] == nil and type(open_return_values2[5]) == "table" and
  open_return_values[2] ~= open_return_values2[2] and open_return_values[5] ~= open_return_values2[5] and
  return_env.SIDE == 1 and return_env2.SIDE == 1,
  "open-result final argument was not forwarded through the returned outer call")
local return_zero_env = { SIDE = 0 }
local return_zero_source = "local function outer(...) SIDE=SIDE+1; return ... end; local function none() return end; return outer('prefix',none())"
local return_zero = assert(runtime_load(return_zero_source,
  "=runtime-ir-open-tail-return-zero", "t", return_zero_env))
local return_zero_values = table.pack(return_zero())
assert(debug.getinfo(return_zero).what == "C" and return_zero_values.n == 1 and
  return_zero_values[1] == "prefix" and return_zero_env.SIDE == 1,
  "zero inner results changed the returned prefix (n=" .. tostring(return_zero_values.n) ..
  ", value=" .. tostring(return_zero_values[1]) .. ", side=" .. tostring(return_zero_env.SIDE) .. ")")
local overflow_env = { SIDE = 0 }
local overflow_oracle_env = { SIDE = 0 }
local overflow_source = [=[
local function outer(...) SIDE = SIDE + 1; return ... end
local function too_many() return 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17 end
return outer(too_many())
]=]
local overflow_oracle = assert(load(overflow_source,
  "=puc-ir-open-tail-return-17", "t", overflow_oracle_env))
local open_overflow = assert(runtime_load(overflow_source,
  "=runtime-ir-open-tail-return-overflow", "t", overflow_env))
assert(debug.getinfo(open_overflow).what == "C" and overflow_env.SIDE == 0)
local overflow_expected = table.pack(overflow_oracle())
local overflow_actual = table.pack(open_overflow())
assert(overflow_actual.n == overflow_expected.n and overflow_actual.n == 17 and
  overflow_actual[1] == 1 and overflow_actual[17] == 17 and
  overflow_env.SIDE == 1 and overflow_oracle_env.SIDE == 1,
  "17-value call-produced open return did not match PUC")
for i = 1, overflow_expected.n do
  assert(overflow_actual[i] == overflow_expected[i],
    "17-value open return differs from PUC at result " .. i)
end
local recovered_return_values = table.pack(open_return_fn())
assert(recovered_return_values.n == 5 and recovered_return_values[1] == "prefix" and
  return_env.SIDE == 2, "wide open-return recovery call changed its earlier result window")
local boundary16_source = "local function outer(...) return ... end; local function sixteen() return 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16 end; return outer(sixteen())"
local boundary16 = assert(runtime_load(boundary16_source,
  "=runtime-ir-open-tail-return-16", "t", {}))
local boundary16_values = table.pack(boundary16())
assert(debug.getinfo(boundary16).what == "C" and boundary16_values.n == 16 and
  boundary16_values[1] == 1 and boundary16_values[16] == 16,
  "sixteen-result open-return boundary did not preserve its count")
local parenthesized_source = "local function none() return end; return collect('prefix',(none()))"
local parenthesized_return = assert(runtime_load(parenthesized_source,
  "=runtime-ir-open-tail-return-parenthesized", "t", calltail_env))
assert(debug.getinfo(parenthesized_return).what == "C")
local parenthesized_values = parenthesized_return()
assert(parenthesized_values.n == 2 and parenthesized_values[1] == "prefix" and
  parenthesized_values[2] == nil,
  "parenthesized inner call did not apply Lua's one-result adjustment")
local zero_outer_source = "local function outer(...) return end; local function none() return end; return outer('prefix',none())"
local zero_outer_return = assert(runtime_load(zero_outer_source,
  "=runtime-ir-open-tail-return-zero-outer", "t", {}))
assert(debug.getinfo(zero_outer_return).what == "C" and table.pack(zero_outer_return()).n ==
  0, "returned outer call did not preserve zero results")
local multi_source = [=[
local function outer()
  local shared = 0
  return function(seed, bump)
    shared = shared + bump
    local localv = seed
    local function add(n)
      shared = shared + n
      localv = localv + n
      return shared, localv, STEP
    end
    local function read() return shared, localv, STEP end
    return add, read
  end
end
SIDE = 1
return outer(), outer()
]=]
local multi_env1, multi_env2 = { STEP = 2 }, { STEP = 10 }
local multi1 = assert(load(multi_source, "=runtime-ir-grandchildren-one", "t", multi_env1))
local multi2 = assert(load(multi_source, "=runtime-ir-grandchildren-two", "t", multi_env2))
assert(debug.getupvalue(multi1, 5) == nil,
  "multi-level closure chunk escaped the IR-only JIT eligibility gate")
local outerA1, outerB1 = multi1()
local outerA2, outerB2 = multi2()
local addA1, readA1 = outerA1(10, 1)
local addA1b, readA1b = outerA1(100, 4)
local addB1, readB1 = outerB1(50, 3)
local addA2, readA2 = outerA2(20, 2)
assert(readA1() == 5 and select(2, readA1()) == 10 and select(3, readA1()) == 2)
local shared, localv, step = addA1(2)
assert(shared == 7 and localv == 12 and step == 2 and readA1b() == 7 and
  select(2, readA1b()) == 100 and readB1() == 3 and select(2, readB1()) == 50 and
  readA2() == 2 and select(2, readA2()) == 20 and multi_env1.SIDE == 1 and multi_env2.SIDE == 1,
  "grandchild captures lost shared cells, lexical locals, environment, or state isolation")
assert(addA1b(1) == 8 and readA1() == 8 and addB1(2) == 5 and addA2(3) == 5)
local grand_ok, grand_err = pcall(addA1, "bad")
assert(not grand_ok and type(grand_err) == "string" and addA1(1) == 9 and readA1() == 9,
  "grandchild error cleanup damaged shared captured state")
local parameter_probe = assert(runtime_load(
  "local function pair(a,b) return a,b end; return pair",
  "=runtime-ir-fixed-parameters", "t", {}))()
local pa, pb = parameter_probe(7)
local qa, qb = parameter_probe(7, 8, 9)
assert(pa == 7 and pb == nil and qa == 7 and qb == 8,
  "fixed parameter registers did not apply Lua nil-padding/truncation: " ..
  tostring(pa) .. "," .. tostring(pb) .. "; " .. tostring(qa) .. "," .. tostring(qb))
do
local parameter_vararg_source = [=[
local function copy(head, ...)
  return head, ...
end
local function forward(head, ...)
  return copy(head, ...)
end
local function make_table(head, ...)
  local t = { "prefix", head, ... }
  return t[1], t[2], t[3], t[4], t[5]
end
local function first_only(head, ...)
  return (...)
end
local function match_marked(head, ...)
  local function mark() SIDE = SIDE + 1; return "coin" end
  local first, last = find(head, mark(), ...)
  return first, last
end
local function update_existing(head, ...)
  local first, last
  first, last = find(head, ...)
  return first, last
end
local function match_parenthesized(head, ...)
  local first, last = find(head, (...))
  return first, last
end
local function discard(head, ...)
  find(head, ...)
  SIDE = SIDE + 1
  return SIDE
end
local function first_type(...)
  local result = type(...)
  return result
end
local function count(...)
  return select("#", ...)
end
return forward, make_table, first_only, match_marked, update_existing,
  match_parenthesized, discard, first_type, count
]=]
local parameter_env1, parameter_env2 = { find = string.find, type = type, select = select, SIDE = 0 },
  { find = string.find, type = type, select = select, SIDE = 0 }
local parameter_factory1 = assert(runtime_load(parameter_vararg_source,
  "=runtime-ir-parameter-varargs-one", "t", parameter_env1))
local parameter_factory2 = assert(runtime_load(parameter_vararg_source,
  "=runtime-ir-parameter-varargs-two", "t", parameter_env2))
local pf1, pt1, po1, pm1, pu1, pp1, pd1, ptype1, pcount1 = parameter_factory1()
local pf2 = parameter_factory2()
assert(debug.getinfo(pf1).what == "C" and debug.getinfo(pt1).what == "C" and
  debug.getinfo(po1).what == "C" and debug.getinfo(pm1).what == "C" and
  debug.getinfo(pu1).what == "C" and debug.getinfo(pp1).what == "C" and
  debug.getinfo(pd1).what == "C" and debug.getinfo(ptype1).what == "C" and
  debug.getinfo(pcount1).what == "C" and
  debug.getinfo(pf2).what == "C",
  "fixed-parameter vararg closures escaped the interpreter tier")
local shared_parameter_value = {}
local pvalues = table.pack(pf1("head", 11, nil, shared_parameter_value))
local pzero = table.pack(pf1("head"))
local pshort = table.pack(pf1())
local ptable = table.pack(pt1("head", 11, nil, 33))
local ptable_zero = table.pack(pt1("head"))
local ptable_parenthesized = table.pack(po1("head", 11, 33))
local pother = table.pack(pf2("other", false, nil))
local pmarked = table.pack(pm1("gold coin", 6, true))
local pexisting = table.pack(pu1("gold coin", "coin", 6, true))
local pparenthesized = table.pack(pp1("gold coin", "coin", 6, true))
local pdiscard = table.pack(pd1("gold coin", "coin"))
local ptype_values = table.pack(ptype1(false, "ignored"))
local pcount_zero = table.pack(pcount1())
local pcount_values = table.pack(pcount1(false, nil))
assert(pvalues.n == 4 and pvalues[1] == "head" and pvalues[2] == 11 and
  pvalues[3] == nil and pvalues[4] == shared_parameter_value and pzero.n == 1 and pzero[1] == "head" and
  pshort.n == 1 and pshort[1] == nil,
  "fixed parameter plus open return lost offset, missing parameter, nil, or zero-vararg count")
assert(ptable.n == 5 and ptable[1] == "prefix" and ptable[2] == "head" and
  ptable[3] == 11 and ptable[4] == nil and ptable[5] == 33 and
  ptable_zero.n == 5 and ptable_zero[1] == "prefix" and ptable_zero[2] == "head" and
  ptable_zero[3] == nil and ptable_zero[4] == nil and ptable_zero[5] == nil and
  ptable_parenthesized.n == 1 and ptable_parenthesized[1] == 11,
  "fixed parameter open table suffix or parenthesized one-result adjustment failed: " ..
  tostring(ptable.n) .. "/" .. tostring(ptable_zero.n) .. "/" .. tostring(ptable_parenthesized.n) .. ":" ..
  tostring(ptable_parenthesized[1]))
assert(pother.n == 3 and pother[1] == "other" and pother[2] == false and pother[3] == nil,
  "fixed-parameter varargs crossed interpreter environments")
assert(pmarked.n == 2 and pmarked[1] == 6 and pmarked[2] == 9 and parameter_env1.SIDE == 2 and
  pexisting.n == 2 and pexisting[1] == 6 and pexisting[2] == 9 and
  pparenthesized.n == 2 and pparenthesized[1] == 6 and pparenthesized[2] == 9 and
  pdiscard.n == 1 and pdiscard[1] == 2 and ptype_values[1] == "boolean" and
  pcount_zero.n == 1 and pcount_zero[1] == 0 and pcount_values[1] == 2,
  string.format("non-tail open-vararg mismatch marked=%s,%s side=%s existing=%s,%s paren=%s,%s discard=%s type=%s count=%s/%s",
    tostring(pmarked[1]), tostring(pmarked[2]), tostring(parameter_env1.SIDE),
    tostring(pexisting[1]), tostring(pexisting[2]), tostring(pparenthesized[1]),
    tostring(pparenthesized[2]), tostring(pdiscard[1]), tostring(ptype_values[1]),
    tostring(pcount_zero[1]), tostring(pcount_values[1])))
local overflow_env = { SIDE = 0 }
local overflow_factory = assert(runtime_load([=[
local function copy(head, ...)
  SIDE = SIDE + 1
  return head, ...
end
return function(head, ...) return copy(head, ...) end
]=], "=runtime-ir-parameter-vararg-overflow", "t", overflow_env))
local overflow_forward = overflow_factory()
local too_many = {}
for i = 1, 16 do too_many[i] = i end
local overflow_results = table.pack(pcall(overflow_forward, "head", table.unpack(too_many, 1, 16)))
assert(debug.getinfo(overflow_forward).what == "C" and overflow_results[1] and
  overflow_results.n == 18 and overflow_results[2] == "head" and overflow_results[3] == 1 and
  overflow_results[18] == 16 and overflow_env.SIDE == 1,
  "17-argument fixed-prefix vararg tail call lost its result count or order")
assert(overflow_forward("head", 11, nil, 33) == "head" and overflow_env.SIDE == 2,
  "wide fixed-prefix vararg call did not recover on a later narrow call")
local non_tail_overflow_env = { SIDE = 0 }
local non_tail_overflow_factory = assert(runtime_load([=[
local function invoke(...)
  SIDE = SIDE + 1
  return ...
end
return function(head, ...)
  local first, second = invoke(head, ...)
  return first, second
end
]=], "=runtime-ir-nontail-vararg-overflow", "t", non_tail_overflow_env))
local non_tail_overflow = non_tail_overflow_factory()
local too_many_non_tail = {}
for i = 1, 16 do too_many_non_tail[i] = i end
local non_tail_results = table.pack(pcall(non_tail_overflow, "head", table.unpack(too_many_non_tail, 1, 16)))
assert(debug.getinfo(non_tail_overflow).what == "C" and non_tail_results[1] and
  non_tail_results.n == 3 and non_tail_results[2] == "head" and non_tail_results[3] == 1 and
  non_tail_overflow_env.SIDE == 1,
  "17-argument non-tail vararg call lost fixed results or order")
local non_tail_values = table.pack(non_tail_overflow("head", 11, nil, 33))
assert(non_tail_values.n == 2 and non_tail_values[1] == "head" and non_tail_values[2] == 11 and
  non_tail_overflow_env.SIDE == 2,
  "wide non-tail open-vararg call did not recover with fixed multiple-result assignment")
end
local deep_parts = { "SIDE=1; " }
for i = 1, 9 do deep_parts[#deep_parts + 1] = "local function f" .. i .. "() " end
deep_parts[#deep_parts + 1] = "return 1; "
for _ = 1, 9 do deep_parts[#deep_parts + 1] = "end; " end
deep_parts[#deep_parts + 1] = "return f1()"
local deep_env = {}
local too_deep, deep_err = load(table.concat(deep_parts), "=runtime-ir-depth-limit", "t", deep_env)
assert(too_deep == nil and type(deep_err) == "string" and deep_env.SIDE == nil,
  "over-depth nested closure tree was not rejected before effects")
local syntax_src = "local = nope"
local syntax, serr = load(syntax_src, "=syntax", "t", {})
assert(syntax == nil and type(serr) == "string")
local type_src = "return 'x' + 1"
local tf = assert(load(type_src, "=type-error", "t", {}))
local tok, terr = pcall(tf)
assert(not tok and type(terr) == "string")
local bf, berr2 = load(string.char(27) .. "Lua", "=binary", nil, {})
assert(bf == nil and berr2:find("binary chunks are not supported by interpreter loading", 1, true))
local mode_src = "return 1"
local modef, modeerr = load(mode_src, "=mode", "b", {})
assert(modef == nil and type(modeerr) == "string")
local find_api = string.find
local find_src = "local first, last = find('gold coin', 'coin'); return first, last"
local find_env = { find = find_api }
local find_fn = assert(load(find_src, "=runtime-ir-api", "t", find_env))
assert(debug.getinfo(find_api).what == "C")
local first, last = find_fn()
assert(first == 6 and last == 9)
local discard_find = assert(load("find('gold coin','coin'); return 1", "=runtime-ir-c-zero-result", "t", find_env))
assert(discard_find() == 1)
local bad_find_src = "local a,b=find('gold coin','['); return a,b"
local bad_find = assert(load(bad_find_src, "=runtime-ir-c-error", "t", find_env))
local cok, cerr = pcall(bad_find)
assert(not cok and type(cerr) == "string")
first, last = find_fn()
assert(first == 6 and last == 9, "C-call error left the interpreter state damaged")
local tail_env = { find = find_api }
local tail_src = "SIDE = 1; return find('gold coin', 'coin')"
local tail_fn, tail_err = load(tail_src, "=runtime-ir-variable-result-tail-call", "t", tail_env)
assert(tail_fn, tail_err)
assert(tail_env.SIDE == nil, "variable-result tail-call source ran at load")
local tail_values = table.pack(tail_fn())
assert(tail_values.n == 2 and tail_values[1] == 6 and tail_values[2] == 9 and tail_env.SIDE == 1,
  "variable-result tail-call forwarding differed from PUC")
local variable_env = { find = find_api, select = select }
local variable_src = "SIDE = 1; local value = select(1, find('gold coin', 'coin')); return value"
local variable_fn, variable_err = load(variable_src, "=unsupported-variable-arity", "t", variable_env)
assert(variable_fn, variable_err)
assert(variable_env.SIDE == nil, "loading open final call argument ran chunk effects")
assert(variable_fn() == 6 and variable_env.SIDE == 1,
  "open final call argument did not expand the inner result list")
local hidden_side_effect = false
hidden_game_api = function() hidden_side_effect = true; return 99 end
local missing_src = "local value = hidden_game_api(); return value"
local missing = assert(load(missing_src, "=missing-api", "t", {}))
local mok, merr = pcall(missing)
assert(not mok and type(merr) == "string" and not hidden_side_effect,
  "explicit environment leaked a global game API")
local call_object_ran = false
local callable_object = setmetatable({}, { __call = function() call_object_ran = true; return 1 end })
local object_call_src = "local value = api(); return value"
local object_call = assert(load(object_call_src, "=unsupported-call-object", "t", { api = callable_object }))
local ook, oerr = pcall(object_call)
assert(not ook and type(oerr) == "string" and not call_object_ran,
  "experimental calls invoked an unapproved __call metamethod: " .. tostring(ook) .. " / " ..
  tostring(oerr) .. " / ran=" .. tostring(call_object_ran))
-- Keep this source dynamic: a literal load() is rewritten by the compiler's
-- static-load pass and would not exercise the runtime JIT policy at all.
local hot_source = string.sub("xreturn 19 + 23", 2)
local hot = assert(load(hot_source, "=tiered-pure", "t", {}))
local tier_name, tier_target = debug.getupvalue(hot, 5)
if tier_name ~= nil then
  assert(tier_name == "jit" and tier_target == nil,
    "tiered JIT closure did not start in the IR tier")
  assert(hot() == 42 and hot() == 42, "cold tiered IR results differ")
  tier_name, tier_target = debug.getupvalue(hot, 5)
  assert(tier_name == "jit" and tier_target == nil,
    "tiered JIT promoted before the hot threshold")
  assert(hot() == 42, "threshold IR result differs")
  tier_name, tier_target = debug.getupvalue(hot, 5)
  assert(tier_name == "jit" and type(tier_target) == "function",
    "hot closure did not install its native JIT target")
  assert(hot() == 42, "promoted native JIT result differs")
  print("OK tiered IR-to-native promotion")
end
do
  (function()
    local numeric_for_source = "local n=...; local checksum=0; for i=1,n do checksum=(checksum+(i%997)*(i%97))%1000000007 end; return checksum"
    local numeric_for = assert(load(numeric_for_source, "=tiered-numeric-for", "t", {}))
    assert(debug.getinfo(numeric_for).what == "C", "numeric-for source did not load as an LNC closure")
    if os.getenv("LUANC_LOAD_POLICY") == "jit" then
      local tier_name, target = debug.getupvalue(numeric_for, 5)
      assert(tier_name == "jit" and target == nil, "numeric-for promoted before its threshold")
      assert(numeric_for(64) == 89440, "numeric-for cold IR result differs")
      tier_name, target = debug.getupvalue(numeric_for, 5)
      assert(tier_name == "jit" and target == nil and numeric_for(0) == 0,
        "numeric-for promoted before its third successful call")
      assert(numeric_for(3.5) == 14, "numeric-for promotion call result differs")
      tier_name, target = debug.getupvalue(numeric_for, 5)
      assert(tier_name == "jit" and type(target) == "function",
        "numeric FORPREP/FORLOOP chunk did not install native code")
      assert(numeric_for("3") == 14, "promoted numeric-for lost numeric-string limit semantics")
      local bad_ok = pcall(numeric_for, "not numeric")
      assert(not bad_ok and numeric_for(64) == 89440,
        "native numeric-for failure damaged later calls")
    else
      assert(numeric_for(64) == 89440 and numeric_for(0) == 0 and
        numeric_for(3.5) == 14 and numeric_for("3") == 14,
        "numeric-for loop differs from the PUC Lua oracle")
      assert(debug.getupvalue(numeric_for, 5) == nil,
        "interpreter-only numeric-for chunk unexpectedly has a JIT target")
    end
    print("OK numeric-for PUC differential and tier policy")
  end)()
end
function lnc_numeric_semantics_test()
  local numeric_policy = os.getenv("LUANC_LOAD_POLICY") or "native"
  local function numeric_chunk(key)
    local src = assert(os.getenv("LUANC_NUMERIC_SOURCE_" .. key), "numeric source missing: " .. key)
    local fn = assert(load(src, "=numeric-semantics-" .. key, "t", {}))
    assert(debug.getinfo(fn).what == "C", "numeric probe did not use an LNC closure")
    fn(1, 2); fn(1, 2); fn(1, 2)
    local tier_name, target = debug.getupvalue(fn, 5)
    if numeric_policy == "jit" then
      assert(tier_name == "jit" and type(target) == "function",
        "numeric helper did not promote before post-promotion probes: " .. key)
    else
      assert(tier_name == nil, "interpreter numeric helper unexpectedly has a JIT target: " .. key)
    end
    return fn
  end
  local add_fn = numeric_chunk("add")
  assert(add_fn(math.maxinteger, 1) == math.mininteger and
    add_fn(math.mininteger, -1) == math.maxinteger,
    "integer addition did not preserve PUC wrap semantics")
  assert(math.type(add_fn(1, 2)) == "integer" and add_fn(1.5, 2) == 3.5 and
    math.type(add_fn(1.5, 2)) == "float" and add_fn("2.5", 4) == 6.5,
    "mixed or numeric-string addition differs from PUC")
  assert(add_fn(10, 4, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14) == 14,
    "16-value promoted call window changed its first two arguments")
  local many_args = { [1] = 1, [3] = "held", [20] = 20 }
  collectgarbage("collect")
  assert(add_fn(10, 4, table.unpack(many_args, 1, 20)) == 14,
    "20-plus-value promoted call window lost arguments or roots")
  local add_hits = 0
  local add_object = setmetatable({}, { __add = function(_, rhs)
    add_hits = add_hits + 1
    return rhs * 2
  end })
  assert(add_fn(add_object, 9) == 18 and add_hits == 1,
    "promoted addition changed table __add result or call count")
  local add_error_hits = 0
  local add_error_object = setmetatable({}, { __add = function()
    add_error_hits = add_error_hits + 1
    error("numeric metamethod failure")
  end })
  local add_ok, add_error = pcall(add_fn, add_error_object, 1)
  assert(not add_ok and type(add_error) == "string" and add_error_hits == 1 and add_fn(2, 3) == 5,
    "numeric metamethod error was repeated or left the call state damaged")
  local nil_ok = pcall(add_fn, nil, 2)
  local missing_ok = pcall(add_fn)
  local bad_ok = pcall(add_fn, "not numeric", 2)
  assert(not nil_ok and not missing_ok and not bad_ok and add_fn(6, 7) == 13,
    "nonnumeric argument failure or recovery differs from PUC")
  local div_fn, idiv_fn, mod_fn = numeric_chunk("div"), numeric_chunk("idiv"), numeric_chunk("mod")
  assert(div_fn(1, 0) == math.huge and div_fn(-1, 0) == -math.huge and
    div_fn(0, 0) ~= div_fn(0, 0) and div_fn("7.5", 2) == 3.75,
    "floating division or numeric-string semantics differ from PUC")
  assert(idiv_fn(-7, 3) == -3 and mod_fn(-7, 3) == 2,
    "floor division or modulo semantics differ from PUC")
  local idiv_zero_ok = pcall(idiv_fn, 1, 0)
  local mod_zero_ok = pcall(mod_fn, 1, 0)
  assert(not idiv_zero_ok and not mod_zero_ok and idiv_fn(9, 2) == 4 and mod_fn(9, 2) == 1,
    "zero-divisor error recovery differs from PUC")
  print("LNC_NUMERIC_RESULT policy=" .. numeric_policy ..
    " overflow=wrap float=3.5 numeric-string=6.5 div-zero=inf,nan idiv=-3 mod=2" ..
    " metamethod-calls=1,1 arities=16,22 error-recovery=ok")
end
lnc_numeric_semantics_test()
lnc_numeric_semantics_test = nil
print("OK experimental source-to-LNCIR1 load")
print("OK fixed-arity open-result calls")
print("OK open-result call return composition")
print("OK open-result final table-list expansion")
print("OK open-vararg final table-list expansion")
print("OK fixed-parameter and non-tail open-vararg call semantics")
]]

phase = os.clock()
ok, err = pcall(function()
  compile_project(source, "=ir-load-integration", host, "dynamic")
end)
if not ok then report(false, "build opt-in interpreter host", tostring(err):gsub("\n.*$", "")); os.exit(1) end
elapsed("generated host build", phase)

local trace = work .. "/compiler.trace"
local cliwrap, ccwrap = work .. "/luanc-wrapper", work .. "/cc-wrapper"
assert(T.run("mkdir -p " .. T.shquote(work .. "/chunks")))
local runtime_source = os.getenv("LUANC_IR_TEST_SOURCE") or
  "ANSWER = VALUE + 1; if VALUE < 4 then return ANSWER * 3, -9007199254740993 // 3 else return 7, -9007199254740993 // 3 end"
T.writefile(cliwrap, "#!/bin/sh\necho cli >> \"$LUANC_TRACE\"\nexec \"$LUANC_REAL\" \"$@\"\n")
T.writefile(ccwrap, "#!/bin/sh\necho cc >> \"$LUANC_TRACE\"\nexec cc \"$@\"\n")
T.run("chmod +x " .. T.shquote(cliwrap) .. " " .. T.shquote(ccwrap))
document_case.stress = os.getenv("LUANC_IR_RUN_GCSTRESS") == "1"
document_case.marker_for = function(policy)
  return document_case.stress and ("LNC_DOCUMENT_INDEXED_STRESS policy=" .. policy .. " " .. document_case.stress_summary ..
    " persistent=1 checkpoints=2 gc=explicit+forced module=C trace=C") or
    ("LNC_DOCUMENT_INDEXED_RESULT policy=" .. policy .. " " .. document_case.summary .. " module=C trace=C")
end
local document_marker = document_case.stress and document_case.marker_for("interpreter") or
  ("LNC_DOCUMENT_INDEXED_RESULT policy=interpreter " .. document_case.summary .. " module=C trace=C")
local gc_env = document_case.stress and "LUANC_GCSTRESS=1 " or "env -u LUANC_GCSTRESS "
local run = string.format("%sLUANC_IR_PROJECT_SOURCE=%s LUANC_IR_PROJECT_EXPECTED=%s LUANC_IR_PROJECT_REQUESTS=%d LUANC_IR_DOCUMENT_SOURCE=%s LUANC_IR_DOCUMENT_TRACE_SOURCE=%s LUANC_IR_DOCUMENT_EXPECTED=%s LUANC_IR_DOCUMENT_STRESS_EXPECTED=%s LUANC_IR_CLOSE_SOURCE=%s LUANC_IR_CLOSE_EXPECTED=%s LUANC_IR_TEST_SOURCE=%s LUANC_EVENT_SOURCE=%s LUANC_MIXED_HELPER_SOURCE=%s LUANC_MIXED_OUTER_SOURCE=%s LUANC_NUMERIC_SOURCE_add=%s LUANC_NUMERIC_SOURCE_div=%s LUANC_NUMERIC_SOURCE_idiv=%s LUANC_NUMERIC_SOURCE_mod=%s LUANC_LOAD_POLICY=interpreter LUANC_JIT_DEBUG=1 LUANC_FASTLIB=%s LUANC_RUNTIME_DIR=%s LUANC_BIN=%s LUANC_REAL=%s CC=%s LUANC_TRACE=%s LUANC_DYNCACHE=%s %s >%s 2>%s",
  gc_env, T.shquote(project_source_path or ""), T.shquote(project_oracle_summary),
  project_requests,
  T.shquote(document_case.source_path), T.shquote(document_case.trace_path), T.shquote(document_case.summary),
  T.shquote(document_case.stress_summary),
  T.shquote(document_case.close_path), T.shquote(document_case.close_summary),
  T.shquote(runtime_source), T.shquote(event_fixture), T.shquote(mixed.helper_source),
  T.shquote(mixed.outer_source), T.shquote(numeric_sources.add), T.shquote(numeric_sources.div),
  T.shquote(numeric_sources.idiv), T.shquote(numeric_sources.mod), T.shquote(fastlib),
  T.shquote(runtime), T.shquote(cliwrap), T.shquote(cli), T.shquote(ccwrap),
  T.shquote(trace), T.shquote(work .. "/chunks"), T.shquote(host), T.shquote(work .. "/host.out"), T.shquote(work .. "/host.err"))
phase = os.clock()
local ran, runerr = T.run(run)
elapsed("generated host runtime", phase)
local output = T.readfile(work .. "/host.out") or ""
local function emit_project_result(text)
  for line in text:gmatch("[^\n]+") do
    if line:find("LNC_OWNER_PROJECT_RESULT ", 1, true) then io.write(line .. "\n") end
  end
end
local no_tools = not T.readfile(trace)
local cache_list = io.popen("find " .. T.shquote(work .. "/chunks") .. " -type f -name '*.so' -print 2>/dev/null")
local chunk_sos = cache_list and cache_list:read("*a") or ""
if cache_list then cache_list:close() end
local no_chunk_cache = chunk_sos == ""
local passed = ran and output:find("OK experimental source%-to%-LNCIR1 load") and
  (not project_source_path or output:find("LNC_OWNER_PROJECT_RESULT policy=interpreter " .. project_oracle_summary, 1, true)) and
  output:find(document_marker, 1, true) and
  output:find("LNC_LEN_FOR_CLOSE_RESULT policy=interpreter values=" .. document_case.close_summary .. " closure=C", 1, true) and
  output:find("OK validated LNCIR cache rechecks replaced bytecode", 1, true) and
  output:find("OK reentrant valid%-bytecode replacement keeps active constants isolated") and
  output:find("OK fixed%-arity open%-result calls") and
  output:find("OK open%-result call return composition") and
  output:find("OK open%-result final table%-list expansion") and
  output:find("OK open%-vararg final table%-list expansion") and
  output:find("OK scalable vararg windows: 96 arguments/results, nil holes, zero args, rooted table", 1, true) and
  output:find("LNC_WIDE_TABLE status=true count=9 sample=prefix:a:d:marked:1:true", 1, true) and
  output:find("OK fixed%-parameter and non%-tail open%-vararg call semantics") and
  output:find("OK nested no%-capture arithmetic closure matches PUC; nested closures remain in IR") and
  output:find("LNC_NUMERIC_RESULT policy=interpreter overflow=wrap float=3.5 numeric-string=6.5 div-zero=inf,nan idiv=-3 mod=2 metamethod-calls=1,1 arities=16,22 error-recovery=ok", 1, true) and
  output:find("OK effectful game event script calls an independently loaded numeric helper", 1, true) and
  output:find("LNC_MIXED_GAME_FIRST 1:7:7;2:22:15;3:41:19 state=3:41:123 policy=interpreter", 1, true) and
  output:find("LNC_EVENT_RESULT " .. event_oracle_summary, 1, true) and
  output:find("LNC_GENERIC_FOR_RESULT " .. generic_for_oracle_summary, 1, true) and
  output:find("OK generic-for multiple results and to-be-closed cleanup: normal, break, error, recovery", 1, true) and
  output:find("LNC_NESTED_CLOSE_RESULT " .. nested_close_oracle_summary, 1, true) and
  output:find("LNC_GENERIC_ARITY_RESULT " .. generic_arity_oracle_summary, 1, true) and
  no_tools and no_chunk_cache
report(passed, "generated Lua load uses interpreter bytes without native chunk build",
  not passed and ((T.readfile(work .. "/host.err") or tostring(runerr)) .. " output=" .. output ..
    " trace=" .. tostring(T.readfile(trace)) .. " chunk-cache=" .. tostring(T.readfile(work .. "/chunks"))) or nil)
if passed then
  emit_project_result(output)
  io.write("event PUC 5.4.9 / generated host: " .. event_oracle_summary .. "\n")
  io.write("generic-for PUC 5.4.9 / generated host: " .. generic_for_oracle_summary .. "\n")
  io.write("nested close PUC 5.4.9 / generated host: " .. nested_close_oracle_summary .. "\n")
  io.write("iterator arities PUC 5.4.9 / generated host: " .. generic_arity_oracle_summary .. "\n")
  io.write("mixed game PUC 5.4.9 / generated host interpreter: " .. mixed.trace .. " state=3:41:123\n")
  io.write("numeric PUC 5.4.9 / generated host interpreter: overflow wrap, coercion, zero-divisor, metamethod and call-window cases matched\n")
  io.write("indexed document PUC 5.4.9 / generated host interpreter: " .. document_case.summary .. " module=C trace=C\n")
  io.write("PUC Lua 5.4.9 / generated host interpreter LEN/FOR/CLOSE: " .. document_case.close_summary .. " closure=C\n")
end
do
local nested_policy_passed = false
if passed then
  nested_policy_passed = true
  for _, policy in ipairs({ "interpreter", "jit" }) do
    local nested_trace = work .. "/nested-" .. policy .. ".trace"
    local nested_cache = work .. "/nested-" .. policy .. "-chunks"
    local nested_out = work .. "/nested-" .. policy .. ".out"
    local nested_err = work .. "/nested-" .. policy .. ".err"
    local nested_env = table.concat({"env LUANC_GCSTRESS=1 LUANC_IR_NESTED_ONLY=1",
      "LUANC_IR_TEST_SOURCE=" .. T.shquote(runtime_source),
      "LUANC_LOAD_POLICY=" .. policy,
      "LUANC_FASTLIB=" .. T.shquote(fastlib),
      "LUANC_RUNTIME_DIR=" .. T.shquote(runtime),
      "LUANC_BIN=" .. T.shquote(cliwrap), "LUANC_REAL=" .. T.shquote(cli),
      "CC=" .. T.shquote(ccwrap), "LUANC_TRACE=" .. T.shquote(nested_trace),
      "LUANC_DYNCACHE=" .. T.shquote(nested_cache), T.shquote(host),
      ">" .. T.shquote(nested_out), "2>" .. T.shquote(nested_err)}, " ")
    local nested_ran, nested_why = T.run(nested_env)
    local nested_output = T.readfile(nested_out) or ""
    local no_compiler_trace = T.readfile(nested_trace) == nil
    local no_native_cache = true
    local nested_files = io.popen("find " .. T.shquote(nested_cache) .. " -type f -name '*.so' -print 2>/dev/null")
    if nested_files then no_native_cache = nested_files:read("*a") == ""; nested_files:close() end
    local nested_marker = "LNC_NESTED_ONLY policy=" .. policy ..
      " forced_gc=true closures=C values=12:35:15 promotion=none"
    local nested_ok = nested_ran and nested_output:find(nested_marker, 1, true) and
      no_compiler_trace and no_native_cache
    nested_policy_passed = nested_policy_passed and nested_ok
    report(nested_ok, "escaping closures remain interpreted under forced GC (" .. policy .. ")",
      not nested_ok and (tostring(nested_why) .. ":" .. nested_output .. tostring(T.readfile(nested_err)) ..
        " trace=" .. tostring(T.readfile(nested_trace))) or nil)
    if nested_ok then io.write(nested_output) end
  end
end
local pregen_passed = false
if passed then
  local compile_ir = require("luanc.backend." .. fast_target .. ".fastlib")
  local module_ir, module_ir_err = compile_ir("load-ir", T.readfile(document_case.source_path),
    "@termlib/document_indexed.lua", 1)
  local trace_ir, trace_ir_err = compile_ir("load-ir", T.readfile(document_case.trace_path),
    "@ir_document_indexed_trace.lua", 1)
  local pregen_src = root .. "/tests/dynamic/ir_document_pregen_harness.c"
  local pregen_runtime = work .. "/ir-document-pregen"
  local pregen_build = work .. "/ir-document-pregen-build.out"
  local pregen_build_err = work .. "/ir-document-pregen-build.err"
  local pregen_module = work .. "/document_indexed.lncir"
  local pregen_trace = work .. "/document_trace.lncir"
  local cc = os.getenv("CC") or "cc"
  local pregen_built, pregen_build_why = false, "LNCIR1 generation failed"
  if module_ir and trace_ir then
    T.writefile(pregen_module, module_ir)
    T.writefile(pregen_trace, trace_ir)
    pregen_built, pregen_build_why = T.run(table.concat({T.shquote(cc),
      "-std=c99 -D_GNU_SOURCE -O0 -g -DLNC_DYNAMIC=1 -DLNC_EXPERIMENTAL_IR_INTERP=1",
      "-I" .. T.shquote(runtime), T.shquote(pregen_src),
      T.shquote(runtime .. "/luanc_rt.c"), T.shquote(runtime .. "/luanc_lib.c"),
      T.shquote(runtime .. "/luanc_co.c"), T.shquote(runtime .. "/luanc_pattern.c"),
      "-lm -ldl -o", T.shquote(pregen_runtime), " >", T.shquote(pregen_build), "2>", T.shquote(pregen_build_err)}, " "))
  else
    pregen_build_why = "module: " .. tostring(module_ir_err) .. "; trace: " .. tostring(trace_ir_err)
  end
  local pregen_details = {}
  pregen_passed = pregen_built
  if pregen_built then
    for _, case in ipairs(document_case.pregen_cases) do
      local args = table.concat({T.shquote(pregen_runtime), T.shquote(pregen_module),
        T.shquote(pregen_trace), tostring(case.iterations), tostring(case.seed),
        T.shquote(case.expected)}, " ")
      local normal_out = work .. "/pregen-normal-" .. case.iterations .. ".out"
      local normal_err = work .. "/pregen-normal-" .. case.iterations .. ".err"
      local stress_out = work .. "/pregen-stress-" .. case.iterations .. ".out"
      local stress_err = work .. "/pregen-stress-" .. case.iterations .. ".err"
      local normal_ran, normal_why = T.run("env -u LUANC_GCSTRESS LUANC_GCSTATS=1 " ..
        args .. " >" .. T.shquote(normal_out) .. " 2>" .. T.shquote(normal_err))
      local stress_ran, stress_why = T.run("env LUANC_GCSTRESS=1 LUANC_GCSTATS=1 " ..
        args .. " >" .. T.shquote(stress_out) .. " 2>" .. T.shquote(stress_err))
      local marker = "LNC_PREGENERATED_DOCUMENT_STRESS " .. case.expected .. " module=C trace=C"
      local normal_text, stress_text = T.readfile(normal_out) or "", T.readfile(stress_out) or ""
      local case_ok = normal_ran and stress_ran and normal_text:find(marker, 1, true) and
        stress_text:find(marker, 1, true)
      pregen_passed = pregen_passed and case_ok
      pregen_details[#pregen_details + 1] = "n=" .. case.iterations .. ",seed=" .. case.seed ..
        " expected=" .. case.expected .. " normal=" .. normal_text ..
        tostring(T.readfile(normal_err) or normal_why) .. " stress=" .. stress_text ..
        tostring(T.readfile(stress_err) or stress_why)
      if case_ok then
        io.write("pre-generated document normal: " .. normal_text)
        io.write("pre-generated document forced-GC: " .. stress_text)
      end
    end
  end
  report(pregen_passed, "pre-generated LNCIR1 document runtime under normal and forced GC",
    not pregen_passed and ("frontend=" .. tostring(module_ir_err or trace_ir_err) ..
      " build=" .. tostring(pregen_build_why) .. ":" .. tostring(T.readfile(pregen_build_err) or pregen_build_err) ..
      " cases=" .. table.concat(pregen_details, "\n")) or nil)
end
passed = passed and nested_policy_passed and pregen_passed
end
if passed then
  local all_passed = passed
  local jit_trace = work .. "/jit-compiler.trace"
  local jit_wrapper, jit_cc_wrapper = work .. "/jit-luanc-wrapper", work .. "/jit-cc-wrapper"
  local jit_out, jit_err = work .. "/jit-host.out", work .. "/jit-host.err"
  local jit_chunks = work .. "/jit-chunks"
  assert(T.run("mkdir -p " .. T.shquote(jit_chunks)))
  T.writefile(jit_wrapper, '#!/bin/sh\necho cli >> "$LUANC_TRACE"\nexec "$LUANC_REAL" "$@"\n')
  T.writefile(jit_cc_wrapper, '#!/bin/sh\necho cc >> "$LUANC_TRACE"\nexec cc "$@"\n')
  T.run("chmod +x " .. T.shquote(jit_wrapper) .. " " .. T.shquote(jit_cc_wrapper))
  local jit_gc = document_case.stress and "LUANC_GCSTRESS=1 " or "env -u LUANC_GCSTRESS "
local jit_run = string.format("%sLUANC_IR_PROJECT_SOURCE=%s LUANC_IR_PROJECT_EXPECTED=%s LUANC_IR_PROJECT_REQUESTS=%d LUANC_IR_DOCUMENT_SOURCE=%s LUANC_IR_DOCUMENT_TRACE_SOURCE=%s LUANC_IR_DOCUMENT_EXPECTED=%s LUANC_IR_DOCUMENT_STRESS_EXPECTED=%s LUANC_IR_CLOSE_SOURCE=%s LUANC_IR_CLOSE_EXPECTED=%s LUANC_IR_TEST_SOURCE=%s LUANC_EVENT_SOURCE=%s LUANC_MIXED_HELPER_SOURCE=%s LUANC_MIXED_OUTER_SOURCE=%s LUANC_NUMERIC_SOURCE_add=%s LUANC_NUMERIC_SOURCE_div=%s LUANC_NUMERIC_SOURCE_idiv=%s LUANC_NUMERIC_SOURCE_mod=%s LUANC_LOAD_POLICY=jit LUANC_JIT_DEBUG=1 LUANC_FASTLIB=%s LUANC_RUNTIME_DIR=%s LUANC_BIN=%s LUANC_REAL=%s CC=%s LUANC_TRACE=%s LUANC_DYNCACHE=%s %s >%s 2>%s",
    jit_gc, T.shquote(project_source_path or ""), T.shquote(project_oracle_summary), project_requests,
    T.shquote(document_case.source_path), T.shquote(document_case.trace_path), T.shquote(document_case.summary),
    T.shquote(document_case.stress_summary),
    T.shquote(document_case.close_path), T.shquote(document_case.close_summary),
    T.shquote(runtime_source), T.shquote(event_fixture), T.shquote(mixed.helper_source),
    T.shquote(mixed.outer_source), T.shquote(numeric_sources.add), T.shquote(numeric_sources.div),
    T.shquote(numeric_sources.idiv), T.shquote(numeric_sources.mod), T.shquote(fastlib),
    T.shquote(runtime), T.shquote(jit_wrapper), T.shquote(cli), T.shquote(jit_cc_wrapper),
    T.shquote(jit_trace), T.shquote(jit_chunks), T.shquote(host), T.shquote(jit_out), T.shquote(jit_err))
  phase = os.clock()
  local jit_ran, jit_runerr = T.run(jit_run)
  elapsed("generated tiered-JIT runtime", phase)
  local jit_stdout, jit_stderr = T.readfile(jit_out) or "", T.readfile(jit_err) or ""
  LNC_PROJECT_JIT_DIAGNOSTICS = ""
  if os.getenv("LUANC_IR_TRACE_JIT_REJECTIONS") == "1" then
    LNC_PROJECT_REJECTION_BEGIN = "LNC_JIT_SCOPE_BEGIN LuaWebFramework/request.lua\n"
    LNC_PROJECT_REJECTION_END = "LNC_JIT_SCOPE_END LuaWebFramework/request.lua"
    LNC_PROJECT_REJECTION_BEGIN_AT = jit_stderr:find(LNC_PROJECT_REJECTION_BEGIN, 1, true)
    LNC_PROJECT_REJECTION_END_AT = LNC_PROJECT_REJECTION_BEGIN_AT and
      jit_stderr:find(LNC_PROJECT_REJECTION_END, LNC_PROJECT_REJECTION_BEGIN_AT + #LNC_PROJECT_REJECTION_BEGIN, true)
    assert(LNC_PROJECT_REJECTION_BEGIN_AT and LNC_PROJECT_REJECTION_END_AT,
      "scoped LuaWebFramework JIT rejection markers were not emitted")
    LNC_PROJECT_JIT_DIAGNOSTICS = jit_stderr:sub(LNC_PROJECT_REJECTION_BEGIN_AT + #LNC_PROJECT_REJECTION_BEGIN,
      LNC_PROJECT_REJECTION_END_AT - 1)
    io.write("LNC_JIT_PROJECT_REJECTION_BEGIN\n" .. LNC_PROJECT_JIT_DIAGNOSTICS ..
      "LNC_JIT_PROJECT_REJECTION_END\n")
  end
  local jit_find_code = T.capture("find " .. T.shquote(jit_chunks) .. " -type f -name '*.so' -print",
    work .. "/jit-files.out", work .. "/jit-files.err", work .. "/jit-files.code")
  local jit_trace_empty = not T.readfile(jit_trace)
  local jit_no_chunk_so = jit_find_code == "0" and (T.readfile(work .. "/jit-files.out") or "") == ""
  local jit_ok = jit_ran and
    (not project_source_path or jit_stdout:find("LNC_OWNER_PROJECT_RESULT policy=jit " .. project_oracle_summary, 1, true)) and
    jit_stdout:find(document_case.stress and document_case.marker_for("jit") or
      ("LNC_DOCUMENT_INDEXED_RESULT policy=jit " .. document_case.summary .. " module=C trace=C"), 1, true) and
    jit_stdout:find("LNC_LEN_FOR_CLOSE_RESULT policy=jit values=" .. document_case.close_summary .. " closure=C", 1, true) and
    jit_stdout:find("OK tiered IR%-to%-native promotion") and
    jit_stdout:find("LNC_NUMERIC_RESULT policy=jit overflow=wrap float=3.5 numeric-string=6.5 div-zero=inf,nan idiv=-3 mod=2 metamethod-calls=1,1 arities=16,22 error-recovery=ok", 1, true) and
    jit_stdout:find("OK effectful game event script calls an independently loaded numeric helper", 1, true) and
    jit_stdout:find("LNC_MIXED_GAME_FIRST 1:7:7;2:22:15;3:41:19 state=3:41:123 policy=jit", 1, true) and
    jit_stderr:find("tiered%-jit: promotion=ok") and jit_stderr:find("tiered%-jit: dispatch=native") and
    (jit_stderr:find("tiered%-jit: fallback=IR reason=unsupported%-opcode") or
      jit_stderr:find("tiered%-jit: fallback=IR reason=nested%-closure")) and
    (os.getenv("LUANC_IR_TRACE_JIT_REJECTIONS") ~= "1" or
      LNC_PROJECT_JIT_DIAGNOSTICS:find("reason=nested%-closure")) and
    jit_trace_empty and jit_no_chunk_so
  report(jit_ok, "hot pure chunk promotes from IR to in-process native JIT",
    not jit_ok and ((jit_runerr or "run failed") .. " output=" .. jit_stdout ..
      " stderr=" .. jit_stderr .. " trace=" .. tostring(T.readfile(jit_trace)) ..
      " files=" .. tostring(T.readfile(work .. "/jit-files.out"))) or nil)
  if jit_ok then emit_project_result(jit_stdout) end
  all_passed = all_passed and jit_ok
  if all_passed and not document_case.stress then
    local game_puc_samples = {}
    for sample = 1, 3 do
      local started = os.clock()
      local game_chunk = assert(load(game_fixture, "=PUC-game-bench", "t", {}))
      local game_run = game_chunk()
      local cold_load = os.clock() - started
      started = os.clock()
      local first = game_result_summary(table.pack(game_run(game_frames)))
      local cold_first_run = os.clock() - started
      assert(first == game_oracle_summary, "PUC game cold result changed")
      for _ = 1, 5 do
        assert(game_result_summary(table.pack(game_run(game_frames))) == game_oracle_summary,
          "PUC game warmup result changed")
      end
      started = os.clock()
      for _ = 1, 100 do
        assert(game_result_summary(table.pack(game_run(game_frames))) == game_oracle_summary,
          "PUC game measured result changed")
      end
      local warm = os.clock() - started
      local measured = string.format(
        "LUANC_GAME_BENCH policy=puc cold_load_us=%.3f cold_first_run_us=%.3f warm_frames_per_sec=%.3f warmup_runs=5 measured_runs=100 frames_per_run=%d measured_frames=%d result=%s promotion_count=0 fallback=none",
        cold_load * 1000000, cold_first_run * 1000000,
        100 * game_frames / math.max(warm, 0.000001), game_frames,
        100 * game_frames, game_oracle_summary)
      game_puc_samples[#game_puc_samples + 1] = measured
      io.write("  " .. measured .. " sample=" .. sample .. "\n")
    end
    local bench_chunks = work .. "/tiered-bench-chunks"
    local bench_trace = work .. "/tiered-bench.trace"
    assert(T.run("mkdir -p " .. T.shquote(bench_chunks)))
    local bench_outputs = {}
    for _, scenario in ipairs({ "tiny", "loop", "game", "mixed-game" }) do
      for _, policy in ipairs({ "interpreter", "jit" }) do
        for sample = 1, 3 do
          local bench_out = work .. string.format("/bench-%s-%s-%d.out", scenario, policy, sample)
          local bench_err = work .. string.format("/bench-%s-%s-%d.err", scenario, policy, sample)
          local command = string.format(
            "env -u LUANC_GCSTRESS -u LUANC_JIT_DEBUG LUANC_TIERED_BENCH=1 LUANC_TIERED_SCENARIO=%s LUANC_GAME_SOURCE=%s LUANC_MIXED_HELPER_SOURCE=%s LUANC_MIXED_OUTER_SOURCE=%s LUANC_MIXED_EXPECTED=%s LUANC_MIXED_TRACE=%s LUANC_LOAD_POLICY=%s LUANC_FASTLIB=%s LUANC_RUNTIME_DIR=%s LUANC_BIN=%s LUANC_REAL=%s CC=%s LUANC_TRACE=%s LUANC_DYNCACHE=%s %s >%s 2>%s",
            scenario, T.shquote(game_fixture), T.shquote(mixed.helper_source), T.shquote(mixed.outer_source),
            T.shquote(mixed.summary), T.shquote(mixed.trace), policy, T.shquote(fastlib), T.shquote(runtime),
            T.shquote(cliwrap), T.shquote(cli), T.shquote(ccwrap),
            T.shquote(bench_trace), T.shquote(bench_chunks), T.shquote(host),
            T.shquote(bench_out), T.shquote(bench_err))
          local bench_ran, bench_runerr = T.run(command)
          local measured = T.readfile(bench_out) or ""
          local stderr = T.readfile(bench_err) or ""
          local expected = scenario == "tiny" and 42 or 89440
          local valid
          if scenario == "game" then
            local fallback = policy == "jit" and "fallback=IR-ineligible" or "fallback=not-applicable"
            valid = bench_ran and measured:find("LUANC_GAME_BENCH policy=" .. policy, 1, true) and
              measured:find("measured_runs=100", 1, true) and
              measured:find("measured_frames=" .. (100 * game_frames), 1, true) and
              measured:find("result=" .. game_oracle_summary, 1, true) and
              measured:find("promotion_count=0", 1, true) and measured:find(fallback, 1, true)
          elseif scenario == "mixed-game" then
            valid = bench_ran and measured:find("LUANC_MIXED_GAME policy=" .. policy, 1, true) and
              measured:find("measured_frames=100000", 1, true) and
              measured:find("result=" .. mixed.summary, 1, true) and
              measured:find("outer_promotion_count=0", 1, true)
            if policy == "jit" then
              valid = valid and measured:find("helper_promotion_count=1 helper_promoted_after_call=3", 1, true) and
                measured:find("direct_native_calls_per_sec=[1-9]", 1)
            else
              valid = valid and measured:find("helper_promotion_count=0 helper_promoted_after_call=0", 1, true) and
                measured:find("direct_native_calls_per_sec=0.000", 1, true)
            end
          else
            valid = bench_ran and
              measured:find("LUANC_TIERED_BENCH scenario=" .. scenario .. " policy=" .. policy, 1, true) and
              measured:find("iterations=100000", 1, true) and
              measured:find("result=" .. expected, 1, true)
          end
          if policy == "jit" and (scenario == "tiny" or scenario == "loop") then
            valid = valid and measured:find("direct_native_calls_per_sec=[1-9]", 1)
            valid = valid and measured:find("promotion_count=1 promoted_after_call=3", 1, true)
          end
          if not valid then
            report(false, "same-clock tiered JIT timing sample " .. scenario .. "/" .. policy .. "/" .. sample,
              tostring(bench_runerr) .. " output=" .. measured .. " stderr=" .. stderr)
            all_passed = false
            break
          end
          bench_outputs[#bench_outputs + 1] = measured:gsub("%s+$", "")
        end
        if not all_passed then break end
      end
      if not all_passed then break end
    end
    local game_probe_out, game_probe_err = work .. "/game-jit-fallback.out", work .. "/game-jit-fallback.err"
    local game_probe_command = string.format(
      "env -u LUANC_GCSTRESS LUANC_JIT_DEBUG=1 LUANC_TIERED_BENCH=1 LUANC_TIERED_SCENARIO=game LUANC_GAME_SOURCE=%s LUANC_LOAD_POLICY=jit LUANC_FASTLIB=%s LUANC_RUNTIME_DIR=%s LUANC_BIN=%s LUANC_REAL=%s CC=%s LUANC_TRACE=%s LUANC_DYNCACHE=%s %s >%s 2>%s",
      T.shquote(game_fixture), T.shquote(fastlib), T.shquote(runtime),
      T.shquote(cliwrap), T.shquote(cli), T.shquote(ccwrap), T.shquote(bench_trace),
      T.shquote(bench_chunks), T.shquote(host), T.shquote(game_probe_out), T.shquote(game_probe_err))
    local game_probe_ran, game_probe_runerr = T.run(game_probe_command)
    local game_probe_stdout, game_probe_stderr = T.readfile(game_probe_out) or "",
      T.readfile(game_probe_err) or ""
    local game_fallback_ok = game_probe_ran and
      game_probe_stdout:find("promotion_count=0 fallback=IR%-ineligible") and
      (game_probe_stderr:find("tiered%-jit: fallback=IR reason=unsupported%-opcode") or
       game_probe_stderr:find("tiered%-jit: fallback=IR reason=nested%-closure"))
    report(game_fallback_ok, "effectful game chunk remains interpreted under JIT policy",
      not game_fallback_ok and (tostring(game_probe_runerr) .. " output=" .. game_probe_stdout ..
        " stderr=" .. game_probe_stderr) or nil)
    local trace_empty = not T.readfile(bench_trace)
    local no_files = T.capture("find " .. T.shquote(bench_chunks) ..
      " -type f -name '*.so' -print", work .. "/bench-files.out",
      work .. "/bench-files.err", work .. "/bench-files.code") == "0" and
      (T.readfile(work .. "/bench-files.out") or "") == ""
    local bench_ok = all_passed and #bench_outputs == 24 and #game_puc_samples == 3 and
      game_fallback_ok and trace_empty and no_files
    report(bench_ok, "same-clock interpreter, tiered JIT, and direct-native timing samples",
      not bench_ok and ("trace=" .. tostring(T.readfile(bench_trace)) ..
        " files=" .. tostring(T.readfile(work .. "/bench-files.out"))) or nil)
    for _, measured in ipairs(bench_outputs) do io.write("  " .. measured .. "\n") end
    all_passed = all_passed and bench_ok
  end
  passed = all_passed
end
if os.getenv("LUANC_IR_KEEP") ~= "1" then T.run("rm -rf " .. T.shquote(work)) end
os.exit(passed and 0 or 1)
