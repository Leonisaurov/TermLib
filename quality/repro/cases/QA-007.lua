-- qa: QA-007
-- kind: run
-- severity: medium
-- summary: io.lines ignores read formats
local path = "qa007.tmp"
local f = assert(io.open(path, "w")); f:write("1 2\n"); f:close()
for a, b in io.lines(path, "n", "n") do print(a + b) end
os.remove(path)
