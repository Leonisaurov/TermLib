-- Dynamic host used by benchmarks/jit.lua: loads one benchmark source chunk
-- at run time and measures compilation/load and warm execution time
-- separately.  Deterministic; the benchmark's stdout is ignored.
if os.getenv("BENCH_SKIP") then os.exit(0) end
local path = assert(os.getenv("BENCH_FILE"))
local f = assert(io.open(path, "rb"))
local src = f:read("*a")
f:close()
local t0 = os.clock()
local chunk, err = load(src, "@" .. path, "t")
local t1 = os.clock()
assert(chunk, err)
local t2 = os.clock()
chunk()
local t3 = os.clock()
io.stderr:write(string.format("load_ms %.3f run_ms %.3f\n",
  (t1 - t0) * 1000, (t3 - t2) * 1000))
